import AppKit

/// Covers: superscript/subscript, \frac, \sqrt, Greek letters, common symbols, grouping braces.
/// Anything outside the subset degrades to literal source text — never a crash, never empty.
enum LatexRenderer {

    // MARK: - public API

    static func looksLikeLatex(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("$") { return true }
        if t.range(of: #"\\[a-zA-Z]+"#, options: .regularExpression) != nil { return true }
        if t.contains("{") && (t.contains("^") || t.contains("_")) { return true }
        return false
    }

    /// Renders the fixture into a pin image. Falls back to literal text on any parse problem.
    static func renderPin(_ source: String) -> CGImage {
        if let image = renderMath(stripDelimiters(source)) {
            return image
        }
        return renderLiteral(source)
    }

    /// Timed render of just the math layout (performance harness entry point).
    static func renderMathTimed(_ source: String) -> (CGImage?, TimeInterval) {
        let start = CFAbsoluteTimeGetCurrent()
        let image = renderMath(stripDelimiters(source))
        return (image, CFAbsoluteTimeGetCurrent() - start)
    }

    static func stripDelimiters(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("$$") && t.hasSuffix("$$") && t.count > 4 {
            t = String(t.dropFirst(2).dropLast(2))
        } else if t.hasPrefix("$") && t.hasSuffix("$") && t.count > 2 {
            t = String(t.dropFirst(1).dropLast(1))
        }
        return t.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - symbols

    static let symbols: [String: String] = [
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ϵ",
        "zeta": "ζ", "eta": "η", "theta": "θ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π",
        "rho": "ρ", "sigma": "σ", "tau": "τ", "upsilon": "υ", "phi": "ϕ",
        "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ",
        "Pi": "Π", "Sigma": "Σ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        "pm": "±", "mp": "∓", "times": "×", "div": "÷", "cdot": "·",
        "infty": "∞", "partial": "∂", "sum": "∑", "prod": "∏", "int": "∫",
        "le": "≤", "leq": "≤", "ge": "≥", "geq": "≥", "ne": "≠", "neq": "≠",
        "approx": "≈", "equiv": "≡", "propto": "∝",
        "rightarrow": "→", "leftarrow": "←", "Rightarrow": "⇒", "Leftarrow": "⇐",
        "in": "∈", "notin": "∉", "subset": "⊂", "supset": "⊃", "cup": "∪", "cap": "∩",
        "forall": "∀", "exists": "∃", "nabla": "∇", "emptyset": "∅",
        "circ": "∘", "bullet": "∙", "ldots": "…", "cdots": "⋯",
        "degree": "°", "angle": "∠", "perp": "⊥", "parallel": "∥",
    ]

    // MARK: - lexer

    enum Token {
        case char(Character)
        case cmd(String)
        case sup, sub, lbrace, rbrace, space
    }

    static func lex(_ s: String) -> [Token] {
        var tokens: [Token] = []
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            switch c {
            case "\\":
                var j = s.index(after: i)
                var name = ""
                while j < s.endIndex, s[j].isLetter {
                    name.append(s[j])
                    j = s.index(after: j)
                }
                if name.isEmpty {
                    // escaped single non-letter char (e.g. \{ \% \,) — keep the char literally
                    if j < s.endIndex {
                        tokens.append(.char(s[j]))
                        i = s.index(after: j)
                    } else {
                        i = j
                    }
                } else {
                    tokens.append(.cmd(name))
                    i = j
                }
            case "^": tokens.append(.sup); i = s.index(after: i)
            case "_": tokens.append(.sub); i = s.index(after: i)
            case "{": tokens.append(.lbrace); i = s.index(after: i)
            case "}": tokens.append(.rbrace); i = s.index(after: i)
            case " ", "\t", "\n": tokens.append(.space); i = s.index(after: i)
            default: tokens.append(.char(c)); i = s.index(after: i)
            }
        }
        return tokens
    }

    // MARK: - parser

    indirect enum Node {
        case text(String)
        case list([Node])
        case sup(base: Node, script: Node)
        case sub(base: Node, script: Node)
        case supsub(base: Node, sup: Node, sub: Node)
        case frac(num: Node, den: Node)
        case sqrt(Node)
    }

    struct Parser {
        var tokens: [Token]
        var pos = 0

        mutating func parse() -> Node {
            parseList(stopAtBrace: false)
        }

        mutating func parseList(stopAtBrace: Bool) -> Node {
            var nodes: [Node] = []
            while pos < tokens.count {
                if case .rbrace = tokens[pos] {
                    if stopAtBrace { break }
                    pos += 1 // unmatched brace: skip, never crash
                    continue
                }
                nodes.append(parseAtomWithScripts())
            }
            if nodes.count == 1 { return nodes[0] }
            return .list(nodes)
        }

        mutating func parseGroup() -> Node {
            // consume one braced group or a single atom
            if pos < tokens.count, case .lbrace = tokens[pos] {
                pos += 1
                let node = parseList(stopAtBrace: true)
                if pos < tokens.count, case .rbrace = tokens[pos] { pos += 1 }
                return node
            }
            return parseSingleAtom()
        }

        mutating func parseSingleAtom() -> Node {
            guard pos < tokens.count else { return .text("") }
            let t = tokens[pos]
            pos += 1
            switch t {
            case .char(let c): return .text(String(c))
            case .space: return .text(" ")
            case .cmd(let name):
                if let sym = symbols[name] { return .text(sym) }
                if name == "frac" {
                    let num = parseGroup()
                    let den = parseGroup()
                    return .frac(num: num, den: den)
                }
                if name == "sqrt" {
                    return .sqrt(parseGroup())
                }
                if name == "left" || name == "right" || name == "big" || name == "Big" {
                    // sizing commands: swallow, then treat following atom plainly
                    return parseSingleAtom()
                }
                // out-of-subset command: literal source text
                return .text("\\" + name)
            case .sup, .sub, .lbrace, .rbrace:
                pos -= 1
                return .text("")
            }
        }

        mutating func parseAtomWithScripts() -> Node {
            if pos < tokens.count, case .lbrace = tokens[pos] {
                pos += 1
                var base = parseList(stopAtBrace: true)
                if pos < tokens.count, case .rbrace = tokens[pos] { pos += 1 }
                base = attachScripts(base)
                return base
            }
            if pos < tokens.count, case .space = tokens[pos] {
                pos += 1
                return .text(" ")
            }
            let base = parseSingleAtom()
            return attachScripts(base)
        }

        mutating func attachScripts(_ base: Node) -> Node {
            var supNode: Node?
            var subNode: Node?
            var consumed = true
            while consumed {
                consumed = false
                if pos < tokens.count, case .sup = tokens[pos], supNode == nil {
                    pos += 1
                    supNode = parseGroup()
                    consumed = true
                }
                if pos < tokens.count, case .sub = tokens[pos], subNode == nil {
                    pos += 1
                    subNode = parseGroup()
                    consumed = true
                }
            }
            switch (supNode, subNode) {
            case let (s?, b?): return .supsub(base: base, sup: s, sub: b)
            case let (s?, nil): return .sup(base: base, script: s)
            case let (nil, b?): return .sub(base: base, script: b)
            default: return base
            }
        }
    }

    // MARK: - layout / rendering

    struct Box {
        var width: CGFloat
        var height: CGFloat
        var ascent: CGFloat  // distance from baseline to top
        var draw: (CGPoint) -> Void  // origin = baseline-left
    }

    static let baseFontSize: CGFloat = 26
    static let scriptScale: CGFloat = 0.7

    static func font(_ size: CGFloat) -> NSFont {
        NSFont.systemFont(ofSize: size)
    }

    static func textBox(_ text: String, size: CGFloat) -> Box {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font(size),
            .foregroundColor: NSColor.black,
        ]
        let str = NSAttributedString(string: text, attributes: attrs)
        let bounds = str.boundingRect(with: NSSize(width: 10000, height: 10000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let w = max(1, ceil(bounds.width))
        let ascent = font(size).ascender
        let descent = -font(size).descender
        return Box(width: w, height: ascent + descent, ascent: ascent) { origin in
            str.draw(at: origin)
        }
    }

    static func hbox(_ boxes: [Box]) -> Box {
        var x: CGFloat = 0
        let width = boxes.reduce(0) { $0 + $1.width }
        let ascent = boxes.map(\.ascent).max() ?? 0
        let descent = boxes.map { $0.height - $0.ascent }.max() ?? 0
        return Box(width: width, height: ascent + descent, ascent: ascent) { origin in
            var dx: CGFloat = 0
            for b in boxes {
                b.draw(CGPoint(x: origin.x + dx, y: origin.y))
                dx += b.width
            }
            _ = x
        }
    }

    static func layout(_ node: Node, size: CGFloat) -> Box {
        switch node {
        case .text(let t):
            return textBox(t, size: size)
        case .list(let nodes):
            return hbox(nodes.map { layout($0, size: size) })
        case .sup(let base, let script):
            return scriptBox(base: layout(base, size: size), sup: layout(script, size: size * scriptScale), sub: nil)
        case .sub(let base, let script):
            return scriptBox(base: layout(base, size: size), sup: nil, sub: layout(script, size: size * scriptScale))
        case .supsub(let base, let sup, let sub):
            return scriptBox(base: layout(base, size: size), sup: layout(sup, size: size * scriptScale), sub: layout(sub, size: size * scriptScale))
        case .frac(let num, let den):
            let numBox = layout(num, size: size)
            let denBox = layout(den, size: size)
            let pad: CGFloat = size * 0.15
            let ruleWidth = max(numBox.width, denBox.width) + pad * 2
            let gap: CGFloat = size * 0.18
            let ruleThickness: CGFloat = max(1, size * 0.045)
            // baseline sits at the rule; numerator above, denominator below
            let ascent = gap + numBox.height
            let descent = gap + denBox.height
            return Box(width: ruleWidth, height: ascent + descent, ascent: ascent) { origin in
                // rule at baseline
                NSColor.black.setFill()
                NSBezierPath(rect: CGRect(x: origin.x, y: origin.y - ruleThickness / 2, width: ruleWidth, height: ruleThickness)).fill()
                // numerator centered above
                let numX = origin.x + (ruleWidth - numBox.width) / 2
                numBox.draw(CGPoint(x: numX, y: origin.y + gap + numBox.height - numBox.ascent))
                // denominator centered below
                let denX = origin.x + (ruleWidth - denBox.width) / 2
                denBox.draw(CGPoint(x: denX, y: origin.y - gap - denBox.height + (denBox.height - denBox.ascent)))
            }
        case .sqrt(let inner):
            let innerBox = layout(inner, size: size)
            let radicalWidth = size * 0.62
            let overline: CGFloat = max(1, size * 0.04)
            let width = radicalWidth + innerBox.width + size * 0.08
            let ascent = innerBox.ascent + overline + size * 0.1
            let height = ascent + (innerBox.height - innerBox.ascent)
            return Box(width: width, height: height, ascent: ascent) { origin in
                // radical glyph sized to cover content height
                let radAttrs: [NSAttributedString.Key: Any] = [
                    .font: font(size * 1.25),
                    .foregroundColor: NSColor.black,
                ]
                let rad = NSAttributedString(string: "√", attributes: radAttrs)
                rad.draw(at: CGPoint(x: origin.x, y: origin.y - (height - ascent) * 0.35))
                // overline above the content
                NSColor.black.setFill()
                let lineY = origin.y + innerBox.ascent + size * 0.06
                NSBezierPath(rect: CGRect(x: origin.x + radicalWidth * 0.72, y: lineY, width: innerBox.width + size * 0.12, height: overline)).fill()
                innerBox.draw(CGPoint(x: origin.x + radicalWidth, y: origin.y))
            }
        }
    }

    static func scriptBox(base: Box, sup: Box?, sub: Box?) -> Box {
        let supWidth = sup?.width ?? 0
        let subWidth = sub?.width ?? 0
        let scriptWidth = max(supWidth, subWidth)
        let width = base.width + scriptWidth + 1
        let supRaise = base.ascent * 0.55
        let subDrop = (base.height - base.ascent) * 0.4 + (sub?.ascent ?? 0) * 0.6
        let supTop = sup.map { supRaise + $0.height } ?? 0
        let subBottom = sub.map { subDrop + ($0.height - $0.ascent) } ?? 0
        let ascent = max(base.ascent, supTop)
        let descent = max(base.height - base.ascent, subBottom)
        return Box(width: width, height: ascent + descent, ascent: ascent) { origin in
            base.draw(origin)
            if let sup {
                sup.draw(CGPoint(x: origin.x + base.width + 1, y: origin.y + supRaise + (sup.height - sup.ascent) - (sup.height - sup.ascent)))
            }
            if let sub {
                sub.draw(CGPoint(x: origin.x + base.width + 1, y: origin.y - subDrop + (sub.height - sub.ascent)))
            }
        }
    }

    static func renderMath(_ source: String) -> CGImage? {
        let tokens = lex(source)
        if tokens.isEmpty { return nil }
        var parser = Parser(tokens: tokens)
        let node = parser.parse()
        return renderNode(node)
    }

    static func renderNode(_ node: Node) -> CGImage {
        let box = layout(node, size: baseFontSize)
        let pad: CGFloat = 14
        let width = ceil(box.width) + pad * 2
        let height = ceil(box.height) + pad * 2
        let size = NSSize(width: max(40, width), height: max(30, height))
        let image = NSImage(size: size)
        image.lockFocusFlipped(false)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: CGRect(origin: .zero, size: size), xRadius: 8, yRadius: 8).fill()
        box.draw(CGPoint(x: pad, y: pad + (box.height - box.ascent)))
        image.unlockFocus()
        return cgImage(image, size: size)
    }

    static func renderLiteral(_ text: String) -> CGImage {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.black,
        ]
        let maxSize = NSSize(width: 560, height: 420)
        let bounds = text.boundingRect(with: maxSize, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
        let size = NSSize(width: max(80, ceil(bounds.width) + 24), height: max(44, ceil(bounds.height) + 20))
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: CGRect(origin: .zero, size: size), xRadius: 8, yRadius: 8).fill()
        text.draw(in: CGRect(x: 12, y: 10, width: size.width - 24, height: size.height - 20), withAttributes: attrs)
        image.unlockFocus()
        return cgImage(image, size: size)
    }

    static func cgImage(_ image: NSImage, size: NSSize) -> CGImage {
        var rect = CGRect(origin: .zero, size: size)
        if let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) {
            return cg
        }
        return CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: CGDataProvider(data: Data([255, 255, 255, 255]) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }
}
