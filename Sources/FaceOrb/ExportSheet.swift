import AppKit
import FaceOrbCore
import FaceOrbKit
import SwiftUI

/// "Save my photos": format, size, which photos, naming, and where. Checks space before writing.
struct ExportSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var options = ExportOptions()
    @State private var destination = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSHomeDirectory())
    // Which photos, their sizes on disk and the free space: worked out in the background when a
    // choice that affects them changes, not while the quality slider moves or the folder name is typed.
    @State private var items: [ExportItem] = []
    @State private var needed: Int64 = 0
    @State private var free: Int64?

    private struct PlanInputs: Equatable {
        var scope: ExportOptions.Scope, naming: ExportOptions.Naming, format: ExportOptions.Format
        var maxPixel: Int?, destination: URL, library: Int
    }

    var body: some View {
        let tooFull = free.map { $0 < needed + DiskCheck.safetyMargin } ?? false

        VStack(alignment: .leading, spacing: 0) {
            Text("Save my photos").font(.title2.weight(.semibold)).padding([.horizontal, .top], 20)
            Form {
                Picker("Photos", selection: $options.scope) {
                    ForEach(ExportOptions.Scope.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Format", selection: $options.format) {
                    ForEach(ExportOptions.Format.allCases, id: \.self) { f in
                        Text(f.title).tag(f).disabled(!ImageExporter.canWrite(f))
                    }
                }
                if options.format.isLossy {
                    LabeledContent("Quality") {
                        HStack {
                            Slider(value: $options.quality, in: 0.5...1)
                            Text("\(Int(options.quality * 100))%").monospacedDigit().frame(width: 44, alignment: .trailing)
                        }
                    }
                }
                Picker("Size", selection: Binding(get: { options.maxPixel ?? 0 }, set: { options.maxPixel = $0 == 0 ? nil : $0 })) {
                    ForEach(ExportOptions.sizeChoices, id: \.0) { label, px in Text(label).tag(px ?? 0) }
                }
                Picker("File names", selection: $options.naming) {
                    ForEach(ExportOptions.Naming.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                LabeledContent("Save to") {
                    HStack {
                        Text((destination.path as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.middle)
                        Button("Choose…", action: chooseFolder).orbGlassButton()
                    }
                }
                TextField("In a new folder named", text: $options.subfolder)
                if let first = items.first {
                    LabeledContent("Example", value: first.fileName)
                }
            }
            .formStyle(.grouped)

            VStack(alignment: .leading, spacing: 6) {
                Text("\(items.count) photos, about \(DiskCheck.describe(needed))"
                     + (free.map { " · \(DiskCheck.describe($0)) free on this disk" } ?? ""))
                    .font(.callout).foregroundStyle(.secondary)
                if tooFull {
                    Label("Not enough free space. When a Mac's disk is full, files can't be saved or even deleted properly. Free some space or pick a smaller size/format.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.callout).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if options.format == .original && options.maxPixel != nil {
                    Text("Resized copies are re-encoded in the original format.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .orbGlassCard()
            .padding(.horizontal, 20)

            HStack {
                if let last = model.lastExport, !last.files.isEmpty {
                    Button("Delete last saved copies (\(last.files.count))", role: .destructive) { model.deleteLastExport() }
                        .orbGlassButton()
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).orbGlassButton()
                Button("Save \(items.count) photos") {
                    model.export(options, to: destination)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .orbGlassButton(prominent: true)
                .disabled(items.isEmpty || tooFull || model.activity.isBusy)
            }
            .buttonBorderShape(.capsule)
            .padding(20)
        }
        .frame(width: 560)
        .orbMono()
        .onAppear { options = model.exportOptions }
        .task(id: PlanInputs(scope: options.scope, naming: options.naming, format: options.format,
                             maxPixel: options.maxPixel, destination: destination, library: model.revision)) {
            let lib = model.lib, matches = model.matches, options = options, destination = destination
            let plan = await Task.detached(priority: .userInitiated) {
                let items = ExportPlanner.plan(lib, options, matches: matches)
                return (items, ExportPlanner.estimatedBytes(items, options), DiskCheck.freeBytes(at: destination))
            }.value
            guard !Task.isCancelled else { return }
            (items, needed, free) = plan
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = destination
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { destination = url }
    }
}
