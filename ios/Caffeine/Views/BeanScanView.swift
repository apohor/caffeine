import SwiftUI
import PhotosUI
import Vision
import CaffeineKit

/// Reads a bag from a photo of its label. The phone recognises the text itself (Vision); only that text goes to the coach (Pro),
/// never the photo.
struct BeanScanView: View {
    let onRead: (CoachAPI.ReadBean) -> Void
    @Environment(CoachModel.self) private var coach
    @Environment(\.dismiss) private var dismiss
    @State private var item: PhotosPickerItem?
    @State private var working = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PhotosPicker(selection: $item, matching: .images) {
                        Label("Choose a photo of the bag", systemImage: "photo")
                    }
                    if working { HStack { ProgressView(); Text("Reading the label…") } }
                    if let message { Text(message).foregroundStyle(.secondary) }
                } footer: {
                    Text("Your phone reads the words on the label. Only those words are sent to Caffeine's coach service and its AI provider to fill in the form (Caffeine Pro). The photo stays on your phone.")
                }
            }
            .navigationTitle("Scan a bag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cancel") { dismiss() } }
            .onChange(of: item) { _, new in
                guard let new else { return }
                Task { await read(new) }
            }
        }
    }

    private func read(_ item: PhotosPickerItem) async {
        working = true
        message = nil
        defer { working = false }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            message = "Couldn't open that photo."
            return
        }
        let text = await Self.recognizeText(in: data)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            message = "No text found on that photo. Try a clearer one of the front of the bag."
            return
        }
        guard let read = await coach.readBean(text: text) else { return }
        if read.confidence == 0 && read.name.isEmpty && read.roaster.isEmpty {
            message = "That doesn't look like a coffee bag."
            return
        }
        onRead(read)
        dismiss()
    }

    /// The text Vision finds in the image, one line per block, read on the phone.
    static func recognizeText(in data: Data) async -> String {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                let handler = VNImageRequestHandler(data: data)
                try? handler.perform([request])
                let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                cont.resume(returning: lines.joined(separator: "\n"))
            }
        }
    }

    /// yyyy-mm-dd to a date.
    static func date(_ s: String) -> Date? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s)
    }
}
