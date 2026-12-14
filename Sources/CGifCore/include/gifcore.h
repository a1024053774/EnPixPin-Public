#ifndef GIFCORE_H
#define GIFCORE_H

#ifdef __cplusplus
extern "C" {
#endif

void *gif_encoder_create(const char *path, int width, int height, int frame_delay_cs);
int gif_encoder_append(void *handle, const unsigned char *pixels, int bytes_per_row, int delay_cs);
void gif_encoder_finish(void *handle);
int gif_encoder_frame_count(const void *handle);
int gif_encoder_suppressed_count(const void *handle);

#ifdef __cplusplus
}
#endif

#endif
