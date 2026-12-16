import CoreText
import Foundation
import CoreGraphics

/// 有界的离线公式排版。仅解析展示语法，不执行命令或读取外部资源。
public enum FormulaError: Error { case invalid, tooLarge }
public enum MathExpression {
    /// UIKit 的选区用 UTF-16 表示。选中文字时用模板包裹，光标进入下一个空参数。
    public static func insert(_ key: String, into source: String, selection: NSRange) -> (source: String, caret: Int)? {
        // Foundation 有时会把代理对中间的空选区对齐到前一个字符，需确认反向转换仍是同一选区。
        let units = source.utf16, count = units.count
        func boundary(_ offset: Int) -> Bool {
            offset == count || !(0xDC00...0xDFFF).contains(units[units.index(units.startIndex, offsetBy: offset)])
        }
        guard selection.location >= 0, selection.location <= count, selection.length >= 0,
              selection.length <= count - selection.location, boundary(selection.location),
              boundary(selection.location + selection.length), let range = Range(selection, in: source),
              NSRange(range, in: source) == selection else { return nil }
        var replacement = key
        if let hole = key.range(of: "{}"), !range.isEmpty {
            replacement.replaceSubrange(hole, with: "{" + String(source[range]) + "}")
        }
        let result = source.replacingCharacters(in: range, with: replacement)
        let offset = replacement.range(of: "{}").map { $0.lowerBound.utf16Offset(in: replacement) + 1 }
        return (result, selection.location + (offset ?? replacement.utf16.count))
    }

    private struct Box {
        var width: CGFloat
        var height: CGFloat
        let paint: (CGContext, CGFloat, CGFloat) -> Void
    }

    private static func glyphs(_ text: String, _ size: CGFloat) -> Box {
        let font = CTFontCreateWithName("TimesNewRomanPSMT" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let w = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        let baseline = ceil(descent)
        return Box(width: ceil(w) + 1, height: ceil(ascent) + baseline) { ctx, x, y in
            ctx.textPosition = CGPoint(x:x, y:y + baseline)
            CTLineDraw(line, ctx)
        }
    }
    private static func row(_ boxes: [Box]) -> Box {
        let h = boxes.map(\.height).max() ?? 0
        return Box(width: boxes.reduce(0) { $0 + $1.width }, height: h) { ctx, x, y in
            var offset = x
            for b in boxes { b.paint(ctx, offset, y + (h-b.height)/2); offset += b.width }
        }
    }
    private struct Parser {
        let chars: [Character]
        var index = 0
        mutating func group(_ size: CGFloat, _ depth: Int) throws -> Box {
            guard index < chars.count, chars[index] == "{" else { throw FormulaError.invalid }
            index += 1
            let result = try parse(size, depth+1)
            guard index < chars.count, chars[index] == "}" else { throw FormulaError.invalid }
            index += 1
            return result
        }
        mutating func parse(_ size: CGFloat, _ depth: Int) throws -> Box {
            guard depth <= 10 else { throw FormulaError.tooLarge }
            var boxes: [Box] = []
            while index < chars.count && chars[index] != "}" {
                let ch = chars[index]; index += 1
                switch ch {
                case "{":
                    index -= 1
                    boxes.append(try group(size, depth))
                case "^", "_":
                    guard !boxes.isEmpty, index < chars.count else { throw FormulaError.invalid }
                    let script: Box
                    if chars[index] == "{" { script = try group(size*0.68, depth) }
                    else if chars[index].isNumber || "+-−".contains(chars[index]) {
                        let start = index
                        if "+-−".contains(chars[index]) { index += 1 }
                        guard index < chars.count, chars[index].isNumber else { throw FormulaError.invalid }
                        while index < chars.count && (chars[index].isNumber || chars[index] == ".") { index += 1 }
                        script = glyphs(String(chars[start..<index]),size*0.68)
                    }
                    else {
                        guard !"}^_\\".contains(chars[index]) else { throw FormulaError.invalid }
                        script = glyphs(String(chars[index]),size*0.68); index += 1
                    }
                    let h = script.height + size*0.72
                    boxes.append(Box(width: script.width, height: h) { ctx,x,y in
                        script.paint(ctx,x,y+(ch == "^" ? h-script.height : 0))
                    })
                case "\\":
                    let start = index
                    while index < chars.count && chars[index].isLetter { index += 1 }
                    let name = String(chars[start..<index])
                    if name == "frac" {
                        let top = try group(size*0.85,depth), bottom = try group(size*0.85,depth)
                        let w = max(top.width,bottom.width) + size*0.25
                        boxes.append(Box(width:w,height:top.height+bottom.height+size*0.24) { ctx,x,y in
                            bottom.paint(ctx,x+(w-bottom.width)/2,y)
                            ctx.fill(CGRect(x:x,y:y+bottom.height+size*0.10,width:w,height:max(1,size*0.04)))
                            top.paint(ctx,x+(w-top.width)/2,y+bottom.height+size*0.24)
                        })
                    } else if name == "sqrt" {
                        let inner = try group(size,depth)
                        let root = glyphs("√",inner.height)
                        boxes.append(Box(width:root.width+inner.width,height:inner.height+4) { ctx,x,y in
                            root.paint(ctx,x,y)
                            inner.paint(ctx,x+root.width,y)
                            ctx.fill(CGRect(x:x+root.width-2,y:y+inner.height+1,width:inner.width+2,height:2))
                        })
                    } else if name == "plot" {
                        guard depth == 0, boxes.isEmpty, index < chars.count, chars[index] == "{",
                              chars.last == "}" else { throw FormulaError.invalid }
                        guard index + 1 < chars.count - 1 else { throw FormulaError.invalid }
                        let spec = try PlotRange(String(chars[(index+1)..<(chars.count-1)]))
                        let expression = spec.expression
                        let curves = try OfflineMath.graph(expression, extent: spec.extent)
                        let equations = try expression.components(separatedBy:";").map { part -> Box in
                            var caption = Parser(chars:Array(part))
                            let box = try caption.parse(size*0.72,depth+1)
                            guard caption.index == part.count, box.width < 1120 else { throw FormulaError.tooLarge }
                            return box
                        }
                        index = chars.count
                        boxes.append(plot(curves,equations,extent: spec.extent))
                    } else if name == "begin" {
                        let marker = Array("{bmatrix}"), end = Array("\\end{bmatrix}")
                        guard chars[index...].starts(with: marker) else { throw FormulaError.invalid }
                        index += marker.count
                        let begin = index
                        while index < chars.count && !chars[index...].starts(with: end) { index += 1 }
                        guard index < chars.count else { throw FormulaError.invalid }
                        let rows = String(chars[begin..<index]).components(separatedBy: "\\\\")
                        index += end.count
                        guard rows.count <= 12 else { throw FormulaError.tooLarge }
                        let cells: [[Box]] = try rows.map { row in
                            try row.components(separatedBy:"&").map { cell in
                                var parser = Parser(chars:Array(cell))
                                let b = try parser.parse(size*0.85,depth+1)
                                guard parser.index == cell.count else { throw FormulaError.invalid }
                                return b
                            }
                        }
                        let count = cells[0].count
                        guard count <= 12, cells.allSatisfy({ $0.count == count }) else { throw FormulaError.invalid }
                        let flat = cells.flatMap { $0 }
                        let cw = (flat.map(\.width).max() ?? 0) + size*0.35
                        let rh = (flat.map(\.height).max() ?? 0) + size*0.16
                        let w = cw*CGFloat(count) + 12, h = rh*CGFloat(cells.count)
                        boxes.append(Box(width:w,height:h) { ctx,x,y in
                            for offset in [CGFloat(0),w-2] {
                                ctx.fill(CGRect(x:x+offset,y:y,width:2,height:h))
                                let dx = offset == 0 ? 0 : w-7
                                for dy in [CGFloat(0),h-2] { ctx.fill(CGRect(x:x+dx,y:y+dy,width:7,height:2)) }
                            }
                            for (i,line) in cells.enumerated() {
                                for (j,b) in line.enumerated() {
                                    b.paint(ctx,x+6+CGFloat(j)*cw+(cw-b.width)/2,y+h-CGFloat(i+1)*rh+(rh-b.height)/2)
                                }
                            }
                        })
                    } else {
                        let names = ["pi":"π","alpha":"α","beta":"β","theta":"θ","sum":"∑","int":"∫",
                                     "infty":"∞","lim":"lim","to":"→","partial":"∂","times":"×","cdot":"·",
                                     "sin":"sin","cos":"cos","tan":"tan","log":"log","ln":"ln","le":"≤","ge":"≥","ne":"≠",
                                     "abs":"abs","exp":"exp","div":"÷","det":"det"]
                        guard let symbol = names[name] else { throw FormulaError.invalid }
                        boxes.append(glyphs(symbol,size))
                    }
                default: boxes.append(glyphs(String(ch),size))
                }
            }
            guard !boxes.isEmpty else { throw FormulaError.invalid }
            return row(boxes)
        }
    }

    // 图像和图例共享同一排版快照。三条曲线用线型区分，断点不跨越渐近线。
    private static func plot(_ curves: [[Double]], _ equations: [Box], extent: Double) -> Box {
        let side: CGFloat = 720, unit = side/10
        let height = equations.reduce(side+48) { $0 + $1.height + 12 }
        let width = max(side+48,(equations.map(\.width).max() ?? 0)+112)
        return Box(width:width,height:height) { c,x,y in
            c.saveGState()
            defer { c.restoreGState() }
            c.translateBy(x:x+width/2,y:y+side/2+24)
            c.setLineCap(.round)
            let r = side/2
            for n in -5...5 {
                let t = CGFloat(n)*unit
                c.setAlpha(n == 0 ? 0.85 : 0.16)
                c.setLineWidth(n == 0 ? 3 : 1)
                c.move(to:CGPoint(x:-r,y:t)); c.addLine(to:CGPoint(x:r,y:t))
                c.move(to:CGPoint(x:t,y:-r)); c.addLine(to:CGPoint(x:t,y:r))
                c.strokePath()
            }
            c.setAlpha(1)
            for n in [-4,-2,2,4] {
                let t = CGFloat(n)*unit
                let label = OfflineMath.format(Double(n) * extent / 5)
                glyphs(label,25).paint(c,t+4,-32)
                glyphs(label,25).paint(c,6,t+3)
            }
            glyphs("x",28).paint(c,r-14,6)
            glyphs("y",28).paint(c,6,r-16)
            let dashes: [[CGFloat]] = [[],[18,10],[3,10],[24,8,3,8],[10,6],[32,8,4,8,4,8]]
            var top = height-r-24
            for (index,samples) in curves.enumerated() {
                c.setLineDash(phase:0,lengths:dashes[index]); c.setLineWidth(4)
                top -= equations[index].height+12
                let middle = top + equations[index].height/2
                c.move(to: CGPoint(x:-width/2+8,y:middle)); c.addLine(to:CGPoint(x:-width/2+82,y:middle))
                c.strokePath()
                equations[index].paint(c,-width/2+100,top)
                c.saveGState()
                c.clip(to:CGRect(x:-r,y:-r,width:side,height:side))
                var previous: CGPoint?
                for (i,value) in samples.enumerated() {
                    guard value.isFinite, abs(value) <= 2 * extent else { previous = nil; continue }
                    let p = CGPoint(x:side*CGFloat(i)/CGFloat(samples.count-1)-r,y:CGFloat(value / extent)*r)
                    if let previous, abs(previous.y-p.y) < side {
                        c.addLine(to:p)
                    } else { c.move(to:p) }
                    previous = p
                }
                c.strokePath()
                c.restoreGState()
            }
        }
    }

    public static func render(_ source: String, argb: UInt32 = 0xff000000) throws -> CGImage {
        guard source.utf8.count <= 2048, !source.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw FormulaError.invalid }
        let box: Box
        if source.hasPrefix(#"\text{"#), source.hasSuffix("}") {
            let text = String(source.dropFirst(6).dropLast())
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw FormulaError.invalid }
            var lines = [Box]()
            for line in text.components(separatedBy: "\n") {
                var chunk = ""
                for character in line {
                    chunk.append(character)
                    if chunk.count == 24 { lines.append(glyphs(chunk,60)); chunk = "" }
                }
                if !chunk.isEmpty || line.isEmpty { lines.append(glyphs(chunk,60)) }
            }
            let rows = lines
            box = Box(width: rows.map(\.width).max() ?? 1, height: CGFloat(rows.count) * 88) { ctx,x,y in
                for (i,row) in rows.reversed().enumerated() { row.paint(ctx,x,y + CGFloat(i)*88) }
            }
        } else {
            var parser = Parser(chars: Array(source))
            box = try parser.parse(60,0)
            guard parser.index == parser.chars.count else { throw FormulaError.invalid }
        }
        guard box.width <= 4080, box.height <= 1520 else { throw FormulaError.tooLarge }
        guard let c = CGContext(data:nil,width:Int(ceil(box.width))+16,height:Int(ceil(box.height))+16,
            bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),
            bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { throw FormulaError.tooLarge }
        c.setFillColor(red:CGFloat((argb>>16)&255)/255,green:CGFloat((argb>>8)&255)/255,blue:CGFloat(argb&255)/255,alpha:1)
        c.setStrokeColor(red:CGFloat((argb>>16)&255)/255,green:CGFloat((argb>>8)&255)/255,blue:CGFloat(argb&255)/255,alpha:1)
        box.paint(c,8,8)
        guard let image = c.makeImage() else { throw FormulaError.invalid }
        return image
    }
}
