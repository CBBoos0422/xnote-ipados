import Foundation
import XNotesCore

@main
struct SharedCoreInterop {
    static func main() throws {
        let codec = NoteCodec()
        let note = try codec.create(documentId: "8a5894d4-5696-40ab-bbf7-b0dd458b4265", width: 800, height: 1000, dpi: 300)
        let values = KotlinDoubleArray(size: 8)
        for (index, value) in [12.345, 20.0, 0.5555, 0.0, 55.0, 80.0, 0.75, 12.0].enumerated() {
            values.set(index: Int32(index), value: value)
        }
        let samples = try SampleBatch(packed: values)
        let ink = try codec.strokeJSON(samples: samples, width: 3, highlighter: false, layerId: "default", argb: -16718218)
        let edited = try note.appendItem(pageIndex: 0, itemJSON: ink)
        let before = try note.page(index: 0)
        let after = try edited.page(index: 0)
        precondition(before.itemCount == 0 && after.itemCount == 1)
        let encoded = try edited.manifestJSON()
        let reopened = try codec.open(manifestJSON: encoded, identityJSON: edited.identityJSON())
        precondition(reopened.documentId == note.documentId)
        let item = try reopened.page(index: 0).item(index: 0)
        precondition(item.propertyJSON(name: "samples") == "[[12.35,20,0.556],[55,80,0.75]]")
        var rejected = false
        do { _ = try codec.open(manifestJSON: "{}", identityJSON: nil) } catch { rejected = true }
        precondition(rejected)
        print("PASS: formal shared note creation, immutable edit, format reopening and Swift error boundary")
    }
}
