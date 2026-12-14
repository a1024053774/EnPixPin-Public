//! gifcore — minimal streaming GIF89a encoder, Rust port of StreamingGIFEncoder.
//! same 256-color palette (6x6x6 cube + 40 grays), same 15-bit LUT quantization,
//! same fixed-width 9-bit LZW with reset-before-transition, same deferred-emission
//! duplicate suppression.

use std::ffi::CStr;
use std::fs::File;
use std::io::Write;
use std::os::raw::{c_char, c_int};

pub struct GifEncoder {
    file: File,
    width: usize,
    height: usize,
    frame_delay_cs: u16,
    wrote_header: bool,
    frame_count: u32,
    suppressed_frames: u32,
    pending_indices: Option<Vec<u8>>,
    pending_delay: u32,
    lut: Vec<u8>,
}

fn build_palette() -> [u8; 256 * 3] {
    let mut palette = [0u8; 256 * 3];
    let mut i = 0;
    for r in 0..6u8 {
        for g in 0..6u8 {
            for b in 0..6u8 {
                palette[i] = r * 51;
                palette[i + 1] = g * 51;
                palette[i + 2] = b * 51;
                i += 3;
            }
        }
    }
    for g in 0..40u8 {
        let v = (g as u16 * 255 / 39) as u8;
        palette[i] = v;
        palette[i + 1] = v;
        palette[i + 2] = v;
        i += 3;
    }
    palette
}

fn build_lut() -> Vec<u8> {
    let mut lut = vec![0u8; 1 << 15];
    for key in 0..(1usize << 15) {
        let r = (((key >> 10) & 31) * 8 + 4) as i32;
        let g = (((key >> 5) & 31) * 8 + 4) as i32;
        let b = ((key & 31) * 8 + 4) as i32;
        let ri = ((r + 25) / 51).min(5);
        let gi = ((g + 25) / 51).min(5);
        let bi = ((b + 25) / 51).min(5);
        let cr = ri * 51;
        let cg = gi * 51;
        let cb = bi * 51;
        let cube_dist = (cr - r) * (cr - r) + (cg - g) * (cg - g) + (cb - b) * (cb - b);
        let lum = (r * 299 + g * 587 + b * 114) / 1000;
        let gray_index = (lum * 39 / 255).min(39);
        let gv = gray_index * 255 / 39;
        let gray_dist = (gv - r) * (gv - r) + (gv - g) * (gv - g) + (gv - b) * (gv - b);
        lut[key] = if gray_dist < cube_dist {
            (216 + gray_index) as u8
        } else {
            (ri * 36 + gi * 6 + bi) as u8
        };
    }
    lut
}

impl GifEncoder {
    fn new(file: File, width: usize, height: usize, frame_delay_cs: u16) -> Self {
        GifEncoder {
            file,
            width,
            height,
            frame_delay_cs,
            wrote_header: false,
            frame_count: 0,
            suppressed_frames: 0,
            pending_indices: None,
            pending_delay: 0,
            lut: build_lut(),
        }
    }

    fn write_header_once(&mut self) {
        if self.wrote_header {
            return;
        }
        self.wrote_header = true;
        let mut header = Vec::with_capacity(800);
        header.extend_from_slice(b"GIF89a");
        header.push((self.width & 0xff) as u8);
        header.push(((self.width >> 8) & 0xff) as u8);
        header.push((self.height & 0xff) as u8);
        header.push(((self.height >> 8) & 0xff) as u8);
        header.push(0xF7);
        header.push(0x00);
        header.push(0x00);
        header.extend_from_slice(&build_palette());
        header.extend_from_slice(&[0x21, 0xFF, 0x0B]);
        header.extend_from_slice(b"NETSCAPE2.0");
        header.extend_from_slice(&[0x03, 0x01, 0x00, 0x00, 0x00]);
        let _ = self.file.write_all(&header);
    }

    fn index_pixels(&self, pixels: *const u8, bytes_per_row: usize) -> Vec<u8> {
        let mut indices = vec![0u8; self.width * self.height];
        let mut out = 0usize;
        for y in 0..self.height {
            let mut offset = y * bytes_per_row;
            for _x in 0..self.width {
                unsafe {
                    let b = *pixels.add(offset) as usize;
                    let g = *pixels.add(offset + 1) as usize;
                    let r = *pixels.add(offset + 2) as usize;
                    let key = ((r & 0xF8) << 7) | ((g & 0xF8) << 2) | (b >> 3);
                    indices[out] = self.lut[key];
                }
                out += 1;
                offset += 4;
            }
        }
        indices
    }

    fn append_frame(&mut self, pixels: *const u8, bytes_per_row: usize, delay_cs: u16) {
        self.write_header_once();
        let indices = self.index_pixels(pixels, bytes_per_row);
        let delay = if delay_cs > 0 { delay_cs as u32 } else { self.frame_delay_cs as u32 };
        let identical = match &self.pending_indices {
            Some(pending) => *pending == indices,
            None => false,
        };
        if identical && self.pending_delay + delay <= 60000 {
            self.pending_delay += delay;
            self.suppressed_frames += 1;
            return;
        }
        self.flush_pending();
        self.pending_indices = Some(indices);
        self.pending_delay = delay;
    }

    fn flush_pending(&mut self) {
        let indices = match self.pending_indices.take() {
            Some(i) => i,
            None => return,
        };
        let delay = self.pending_delay.min(65535) as u16;
        self.pending_delay = 0;
        let mut frame = Vec::with_capacity(64);
        frame.extend_from_slice(&[
            0x21, 0xF9, 0x04, 0x00,
            (delay & 0xff) as u8,
            ((delay >> 8) & 0xff) as u8,
            0x00, 0x00,
        ]);
        frame.push(0x2C);
        frame.extend_from_slice(&[0, 0, 0, 0]);
        frame.push((self.width & 0xff) as u8);
        frame.push(((self.width >> 8) & 0xff) as u8);
        frame.push((self.height & 0xff) as u8);
        frame.push(((self.height >> 8) & 0xff) as u8);
        frame.push(0x00);
        frame.push(0x08);
        frame.extend_from_slice(&lzw_encode(&indices));
        frame.push(0x00);
        let _ = self.file.write_all(&frame);
        self.frame_count += 1;
    }

    fn finish(mut self) {
        self.flush_pending();
        let _ = self.file.write_all(&[0x3B]);
    }
}

fn lzw_encode(indices: &[u8]) -> Vec<u8> {
    const MIN_CODE_SIZE: i32 = 8;
    let clear_code = 1 << MIN_CODE_SIZE; // 256
    let end_code = clear_code + 1;
    let code_size = (MIN_CODE_SIZE + 1) as u32; // constant 9 bits

    let mut output: Vec<u8> = Vec::with_capacity(indices.len() + 16);
    let mut bit_buffer: u32 = 0;
    let mut bit_count: u32 = 0;

    macro_rules! emit {
        ($code:expr) => {{
            bit_buffer |= ($code as u32) << bit_count;
            bit_count += code_size;
            while bit_count >= 8 {
                output.push((bit_buffer & 0xff) as u8);
                bit_buffer >>= 8;
                bit_count -= 8;
            }
        }};
    }

    const TABLE_SIZE: usize = 1 << 14;
    let mut table = vec![-1i64; TABLE_SIZE];

    macro_rules! reset_table {
        () => {
            for e in table.iter_mut() {
                *e = -1;
            }
        };
    }

    let hash_key = |key: i32| -> usize {
        ((key as i64).wrapping_mul(2_654_435_761) as usize) & (TABLE_SIZE - 1)
    };

    emit!(clear_code);
    reset_table!();
    let mut next_code = clear_code + 2;

    if indices.is_empty() {
        emit!(end_code);
        if bit_count > 0 {
            output.push((bit_buffer & 0xff) as u8);
        }
        return blockify(&output);
    }

    let mut prefix = indices[0] as i32;
    for &byte in &indices[1..] {
        let b = byte as i32;
        let key = (prefix << 8) | b;
        let mut slot = hash_key(key);
        let mut found = -1i32;
        let mut probe = 0;
        while probe < TABLE_SIZE {
            let entry = table[slot];
            if entry == -1 {
                break;
            }
            if (entry >> 16) as i32 == key {
                found = (entry & 0xffff) as i32;
                break;
            }
            slot = (slot + 1) & (TABLE_SIZE - 1);
            probe += 1;
        }
        if found >= 0 {
            prefix = found;
        } else {
            emit!(prefix);
            if next_code < 510 {
                table[slot] = ((key as i64) << 16) | (next_code as i64);
                next_code += 1;
            } else {
                emit!(clear_code);
                reset_table!();
                next_code = clear_code + 2;
            }
            prefix = b;
        }
    }
    emit!(prefix);
    emit!(end_code);
    if bit_count > 0 {
        output.push((bit_buffer & 0xff) as u8);
    }
    blockify(&output)
}

fn blockify(data: &[u8]) -> Vec<u8> {
    let mut result = Vec::with_capacity(data.len() + data.len() / 255 + 2);
    let mut offset = 0;
    while offset < data.len() {
        let chunk = (data.len() - offset).min(255);
        result.push(chunk as u8);
        result.extend_from_slice(&data[offset..offset + chunk]);
        offset += chunk;
    }
    result
}

// ---------- C ABI ----------

/// Create an encoder writing to `path` (NUL-terminated UTF-8). Returns null on failure.
#[no_mangle]
pub extern "C" fn gif_encoder_create(
    path: *const c_char,
    width: c_int,
    height: c_int,
    frame_delay_cs: c_int,
) -> *mut GifEncoder {
    if path.is_null() || width <= 0 || height <= 0 {
        return std::ptr::null_mut();
    }
    let path_str = unsafe {
        match CStr::from_ptr(path).to_str() {
            Ok(s) => s,
            Err(_) => return std::ptr::null_mut(),
        }
    };
    let file = match File::create(path_str) {
        Ok(f) => f,
        Err(_) => return std::ptr::null_mut(),
    };
    let encoder = GifEncoder::new(
        file,
        width as usize,
        height as usize,
        frame_delay_cs.max(2) as u16,
    );
    Box::into_raw(Box::new(encoder))
}

/// Append one BGRA frame. delay_cs <= 0 means "use the encoder default".
/// Returns 0 on success, nonzero on invalid args.
#[no_mangle]
pub extern "C" fn gif_encoder_append(
    handle: *mut GifEncoder,
    pixels: *const u8,
    bytes_per_row: c_int,
    delay_cs: c_int,
) -> c_int {
    if handle.is_null() || pixels.is_null() || bytes_per_row <= 0 {
        return 1;
    }
    unsafe {
        (*handle).append_frame(pixels, bytes_per_row as usize, delay_cs.max(0) as u16);
    }
    0
}

/// Flush, write trailer, close and free. Consumes the handle.
#[no_mangle]
pub extern "C" fn gif_encoder_finish(handle: *mut GifEncoder) {
    if handle.is_null() {
        return;
    }
    unsafe {
        let encoder = Box::from_raw(handle);
        encoder.finish();
    }
}

#[no_mangle]
pub extern "C" fn gif_encoder_frame_count(handle: *const GifEncoder) -> c_int {
    if handle.is_null() {
        return 0;
    }
    unsafe { (*handle).frame_count as c_int }
}

#[no_mangle]
pub extern "C" fn gif_encoder_suppressed_count(handle: *const GifEncoder) -> c_int {
    if handle.is_null() {
        return 0;
    }
    unsafe { (*handle).suppressed_frames as c_int }
}
