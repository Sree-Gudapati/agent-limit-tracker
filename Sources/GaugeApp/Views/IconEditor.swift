import SwiftUI
import Vision

struct IconSelection: Identifiable {
    let id = UUID()
    let image: NSImage
    let existingName: String?
}

struct IconEditor: View {
    let original: NSImage
    let apply: (NSImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var removeBackground = false
    @State private var cutout: NSImage?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 14) {
            Text("Preview icon").font(.headline)
            let preview = removeBackground ? cutout : original
            Image(nsImage: preview ?? original)
                .resizable().scaledToFill()
                .frame(width: 112, height: 112)
                .background(.quaternary)
                .clipShape(RoundedRectangle(cornerRadius: 24))
                .overlay {
                    if preview == nil {
                        ProgressView().padding(10).background(.regularMaterial, in: Circle())
                    }
                }
            Toggle("Remove background", isOn: $removeBackground)
                .toggleStyle(.checkbox)
            Text(failed ? "Couldn’t isolate the subject. Try another image or keep the original."
                 : "Processed on this Mac. Your original file stays unchanged.")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Use Icon") {
                    guard let preview else { return }
                    dismiss()
                    apply(preview)
                }.keyboardShortcut(.defaultAction).disabled(preview == nil)
            }
        }
        .padding(22).frame(width: 300)
        .task(id: removeBackground) {
            guard removeBackground, cutout == nil else { return }
            failed = false
            if let input = original.cgImage(forProposedRect: nil, context: nil, hints: nil),
               let result = await Self.foreground(input) {
                guard !Task.isCancelled else { return }
                cutout = NSImage(cgImage: result, size: original.size)
            } else if !Task.isCancelled {
                failed = true
                removeBackground = false
            }
        }
    }

    nonisolated static func foreground(_ input: CGImage) async -> CGImage? {
        let handler = VNImageRequestHandler(cgImage: input)
        let request = VNGenerateForegroundInstanceMaskRequest()
        do {
            try handler.perform([request])
            guard !Task.isCancelled, let observation = request.results?.first,
                  !observation.allInstances.isEmpty else { return nil }
            let buffer = try observation.generateMaskedImage(
                ofInstances: observation.allInstances, from: handler, croppedToInstancesExtent: false)
            let image = CIImage(cvPixelBuffer: buffer)
            return CIContext().createCGImage(image, from: image.extent)
        } catch {
            return nil
        }
    }
}
