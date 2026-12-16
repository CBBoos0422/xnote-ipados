import CoreGraphics
import Foundation
import Vision

/// 只对选区中的笔画生成黑白位图，不读底下的 PDF、图片或其他笔记。
public enum InkRecognition {
    public static func raster(_ strokes: [[CGPoint]]) throws -> CGImage {
        guard (1...512).contains(strokes.count) else { throw MathIssue.limit }
        var box = CGRect.null, count = 0
        for stroke in strokes {
            for p in stroke {
                count += 1
                guard count <= 32768, p.x.isFinite, p.y.isFinite, abs(p.x) < 1e12, abs(p.y) < 1e12 else { throw MathIssue.limit }
                box = box.union(CGRect(origin: p, size: CGSize(width: 1, height: 1)))
            }
        }
        guard !box.isNull else { throw MathIssue.syntax }
        let scale = min(1920 / box.width, 1200 / box.height)
        let w = Int(ceil(box.width * scale)) + 80, h = Int(ceil(box.height * scale)) + 80
        guard let c = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue) else { throw MathIssue.limit }
        c.setFillColor(gray:1,alpha:1)
        c.fill(CGRect(x:0,y:0,width:w,height:h))
        c.setStrokeColor(gray:0,alpha:1)
        c.setFillColor(gray:0,alpha:1)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        let width = min(14,max(3,box.height * scale / 22))
        c.setLineWidth(width)
        func project(_ p: CGPoint) -> CGPoint {
            CGPoint(x:40 + (p.x-box.minX)*scale,y:CGFloat(h)-40-(p.y-box.minY)*scale)
        }
        for stroke in strokes {
            try Task.checkCancellation()
            guard let p = stroke.first else { continue }
            if stroke.count == 1 {
                let at = project(p)
                c.fillEllipse(in:CGRect(x:at.x-width/2,y:at.y-width/2,width:width,height:width))
            } else {
                c.addLines(between:stroke.map(project))
                c.strokePath()
            }
        }
        guard let image = c.makeImage() else { throw MathIssue.limit }
        return image
    }

    public static func recognize(_ strokes: [[CGPoint]], math: Bool) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = try request.supportedRecognitionLanguages()
        let languages = (math ? ["en-US"] : ["zh-Hans", "en-US"]).filter(supported.contains)
        guard !languages.isEmpty else { throw MathIssue.domain }
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = !math
        try VNImageRequestHandler(cgImage:raster(strokes),options:[:]).perform([request])
        try Task.checkCancellation()
        let value = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: math ? " " : "\n").trimmingCharacters(in:.whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.count <= 2040 else { throw MathIssue.syntax }
        if math { return normalizeMath(value) }
        return value
    }

    public static func normalizeMath(_ source: String) -> String {
        let pairs = [("−","-"),("＝","="),("×","*"),("÷","/"),("²","^2"),("³","^3"),("（","("),("）",")")]
        return pairs.reduce(source) { $0.replacingOccurrences(of:$1.0,with:$1.1) }
    }
}
