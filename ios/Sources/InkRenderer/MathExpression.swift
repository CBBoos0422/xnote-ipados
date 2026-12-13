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
                                     "sin":"sin","cos":"cos","tan":"tan","log":"log","ln":"ln","le":"≤","ge":"≥","ne":"≠"]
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

    public static func render(_ source: String, argb: UInt32 = 0xff000000) throws -> CGImage {
        guard source.utf8.count <= 2048, !source.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw FormulaError.invalid }
        var parser = Parser(chars: Array(source))
        let box = try parser.parse(60,0)
        guard parser.index == parser.chars.count else { throw FormulaError.invalid }
        guard box.width <= 4080, box.height <= 1520 else { throw FormulaError.tooLarge }
        guard let c = CGContext(data:nil,width:Int(ceil(box.width))+16,height:Int(ceil(box.height))+16,
            bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),
            bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { throw FormulaError.tooLarge }
        c.setFillColor(red:CGFloat((argb>>16)&255)/255,green:CGFloat((argb>>8)&255)/255,blue:CGFloat(argb&255)/255,alpha:1)
        box.paint(c,8,8)
        guard let image = c.makeImage() else { throw FormulaError.invalid }
        return image
    }
}
