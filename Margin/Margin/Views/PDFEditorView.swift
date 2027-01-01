import PDFKit
import SwiftUI
import WebKit

/// A PDF opened for editing: highlight text, fill in form fields, add text and a signature,
/// then save a copy to Downloads. The original page in the tab stays untouched.
@Observable
final class PDFEditor {
    enum Tool: Equatable { case select, text, signature }

    let document: PDFDocument
    let fileName: String
    var tool = Tool.select
    /// Text placed with the text tool.
    var pendingText = ""
    /// The signature drawn this session. Kept in memory only, never saved by Margin.
    var signature: NSImage?
    var isDrawingSignature = false
    private(set) var hasChanges = false
    private(set) var added: [(annotation: PDFAnnotation, page: PDFPage)] = []
    /// Set by the PDF view so toolbar actions can read the current text selection.
    @ObservationIgnored weak var view: PDFView?

    init(document: PDFDocument, fileName: String) {
        self.document = document
        self.fileName = fileName
    }

    // MARK: Editing

    /// Yellow highlight over the selected text, line by line.
    func highlightSelection() {
        guard let selection = view?.currentSelection else { return }
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let annotation = PDFAnnotation(bounds: line.bounds(for: page), forType: .highlight, withProperties: nil)
                annotation.color = NSColor.systemYellow.withAlphaComponent(0.5)
                add(annotation, to: page)
            }
        }
        view?.clearSelection()
    }

    /// Places text or the signature where the user clicked, depending on the tool.
    func place(at point: CGPoint, on page: PDFPage) {
        switch tool {
        case .select:
            return
        case .text:
            let text = pendingText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            let font = NSFont.systemFont(ofSize: 12)
            let size = (text as NSString).size(withAttributes: [.font: font])
            let bounds = CGRect(x: point.x, y: point.y - size.height / 2, width: size.width + 8, height: size.height + 4)
            let annotation = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
            annotation.contents = text
            annotation.font = font
            annotation.fontColor = .black
            annotation.color = .clear
            annotation.border = PDFBorder()
            annotation.border?.lineWidth = 0
            add(annotation, to: page)
        case .signature:
            guard let signature else { return }
            let width: CGFloat = 160
            let height = width * signature.size.height / max(signature.size.width, 1)
            let bounds = CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height)
            add(ImageAnnotation(image: signature, bounds: bounds), to: page)
        }
        tool = .select
    }

    func undo() {
        guard let last = added.popLast() else { return }
        last.page.removeAnnotation(last.annotation)
        hasChanges = !added.isEmpty || hasChanges
    }

    private func add(_ annotation: PDFAnnotation, to page: PDFPage) {
        page.addAnnotation(annotation)
        added.append((annotation, page))
        hasChanges = true
    }

    /// Notes that a form field changed, so "Sichern" knows there is something to save.
    func noteFormChange() { hasChanges = true }

    // MARK: Saving

    /// Writes "<name> (bearbeitet).pdf" to Downloads. With a signature the pages are flattened,
    /// since PDFKit cannot store how a picture annotation looks; text stays selectable otherwise.
    func save() throws -> URL {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileWriteUnknown)
        }
        let base = (fileName as NSString).deletingPathExtension
        let url = Self.uniqueURL(in: downloads, name: "\(base) (bearbeitet)", ext: "pdf")
        let hasPictures = added.contains { $0.annotation is ImageAnnotation }
        if hasPictures {
            guard let data = flattened() else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url)
        } else if !document.write(to: url) {
            throw CocoaError(.fileWriteUnknown)
        }
        hasChanges = false
        return url
    }

    private func flattened() -> Data? {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { return nil }
        for index in 0 ..< document.pageCount {
            guard let page = document.page(at: index) else { continue }
            var box = page.bounds(for: .mediaBox)
            let info = [kCGPDFContextMediaBox as String: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary
            context.beginPDFPage(info)
            page.draw(with: .mediaBox, to: context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    static func uniqueURL(in directory: URL, name: String, ext: String) -> URL {
        var url = directory.appendingPathComponent(name).appendingPathExtension(ext)
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(name) \(counter)").appendingPathExtension(ext)
            counter += 1
        }
        return url
    }
}

/// A picture on a PDF page (the signature).
final class ImageAnnotation: PDFAnnotation {
    private let image: NSImage

    init(image: NSImage, bounds: CGRect) {
        self.image = image
        super.init(bounds: bounds, forType: .stamp, withProperties: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        context.draw(cgImage, in: bounds)
    }
}

extension BrowserTab {
    /// Fetches the PDF through the tab's own network path (cookies, Tor proxy) and opens it
    /// in the editor.
    func openPDFEditor() {
        guard isPDF, let url else { return }
        let fetcher = PDFFetcher { [weak self] fileURL in
            guard let self else { return }
            guard let fileURL, let document = PDFDocument(url: fileURL) else {
                pdfFetcher = nil
                return
            }
            let name = url.lastPathComponent.isEmpty ? "Dokument.pdf" : url.lastPathComponent
            pdfEditor = PDFEditor(document: document, fileName: name)
        }
        pdfFetcher = fetcher
        webView.startDownload(using: URLRequest(url: url)) { download in
            download.delegate = fetcher
        }
    }

    func closePDFEditor() {
        pdfEditor = nil
        pdfFetcher = nil
    }
}

/// Downloads the tab's PDF into Margin's temporary folder.
final class PDFFetcher: NSObject, WKDownloadDelegate {
    private let completion: (URL?) -> Void
    private var destination: URL?

    init(completion: @escaping (URL?) -> Void) {
        self.completion = completion
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("pdf")
        destination = url
        return url
    }

    func downloadDidFinish(_ download: WKDownload) {
        completion(destination)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        completion(nil)
    }
}

// MARK: - Views

/// The editor over the page card: toolbar on top, the document below.
struct PDFEditorView: View {
    @Bindable var editor: PDFEditor
    let state: BrowserState
    let onClose: () -> Void

    @State private var saveError: String?

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            PDFKitView(editor: editor)
        }
        .background(Theme.page)
        .sheet(isPresented: $editor.isDrawingSignature) {
            SignaturePad { image in
                editor.signature = image
                editor.tool = .signature
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.richtext")
                .foregroundStyle(Theme.secondaryLabel)
            Text(editor.fileName)
                .font(Theme.font(13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 220, alignment: .leading)

            Divider().frame(height: 18)

            Button { editor.highlightSelection() } label: {
                Label("Markieren", systemImage: "highlighter")
            }
            .help(String(localized: "Erst Text im PDF auswählen, dann markieren"))

            toolButton(.text, String(localized: "Text"), "textformat")
            if editor.tool == .text {
                TextField("Text, dann ins PDF klicken", text: $editor.pendingText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
            }

            Button {
                if editor.signature == nil { editor.isDrawingSignature = true } else { editor.tool = .signature }
            } label: {
                Label("Unterschreiben", systemImage: "signature")
            }
            .buttonStyle(.bordered)
            .tint(editor.tool == .signature ? Theme.accent : nil)
            .contextMenu {
                Button("Neue Unterschrift zeichnen") { editor.isDrawingSignature = true }
            }
            .help(editor.signature == nil
                  ? String(localized: "Unterschrift zeichnen, dann ins PDF klicken")
                  : String(localized: "Ins PDF klicken, um die Unterschrift zu setzen. Rechtsklick: neu zeichnen."))

            Button { editor.undo() } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(editor.added.isEmpty)
            .help(String(localized: "Rückgängig"))

            Spacer(minLength: 8)

            if let hint {
                Text(hint)
                    .font(Theme.font(12))
                    .foregroundStyle(Theme.accent)
            }

            Button("Sichern", action: save)
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!editor.hasChanges)
                .help(String(localized: "Speichert eine Kopie in deinen Downloads"))
            Button("Fertig", action: onClose)
                .buttonStyle(.borderedProminent)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        .padding(.horizontal, 14)
        .frame(height: 50)
        .alert("PDF konnte nicht gesichert werden", isPresented: .constant(saveError != nil)) {
            Button("OK") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    private var hint: String? {
        switch editor.tool {
        case .select: nil
        case .text: editor.pendingText.isEmpty ? nil : String(localized: "Ins PDF klicken")
        case .signature: String(localized: "Ins PDF klicken, um zu unterschreiben")
        }
    }

    private func toolButton(_ tool: PDFEditor.Tool, _ title: String, _ symbol: String) -> some View {
        Button { editor.tool = editor.tool == tool ? .select : tool } label: {
            Label(title, systemImage: symbol)
        }
        .tint(editor.tool == tool ? Theme.accent : nil)
    }

    private func save() {
        do {
            let url = try editor.save()
            state.showNotice(.init(text: String(localized: "PDF gesichert: \(url.lastPathComponent)"), fileURL: url))
        } catch {
            saveError = error.localizedDescription
        }
    }
}

/// PDFKit's view, with clicks routed to the editor while a placing tool is active.
private struct PDFKitView: NSViewRepresentable {
    let editor: PDFEditor

    func makeNSView(context: Context) -> PlacingPDFView {
        let view = PlacingPDFView()
        view.document = editor.document
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .underPageBackgroundColor
        view.editor = editor
        editor.view = view
        NotificationCenter.default.addObserver(
            forName: .PDFViewAnnotationHit, object: view, queue: .main
        ) { _ in MainActor.assumeIsolated { editor.noteFormChange() } }
        return view
    }

    func updateNSView(_ view: PlacingPDFView, context: Context) {}
}

final class PlacingPDFView: PDFView {
    weak var editor: PDFEditor?

    override func mouseDown(with event: NSEvent) {
        guard let editor, editor.tool != .select else { return super.mouseDown(with: event) }
        let point = convert(event.locationInWindow, from: nil)
        guard let page = page(for: point, nearest: true) else { return }
        editor.place(at: convert(point, to: page), on: page)
    }

    override func keyDown(with event: NSEvent) {
        // Typing into form fields counts as a change worth saving.
        editor?.noteFormChange()
        super.keyDown(with: event)
    }
}

/// Draw a signature with the mouse or trackpad.
private struct SignaturePad: View {
    let onDone: (NSImage) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []

    private let size = CGSize(width: 460, height: 180)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Unterschrift zeichnen")
                .font(Theme.font(17, weight: .semibold))
            canvas
                .frame(width: size.width, height: size.height)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Color.black.opacity(0.15)).frame(height: 1).padding(.horizontal, 24).padding(.bottom, 40)
                }
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.separator))
            Text("Margin behält die Unterschrift nur, bis du Margin beendest.")
                .font(Theme.font(11))
                .foregroundStyle(Theme.tertiaryLabel)
            HStack {
                Button("Löschen") { strokes = []; current = [] }
                    .disabled(strokes.isEmpty)
                Spacer()
                Button("Abbrechen") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Übernehmen") {
                    if let image = render() { onDone(image) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(strokes.isEmpty)
            }
        }
        .padding(22)
    }

    private var canvas: some View {
        Canvas { context, _ in
            for stroke in strokes + [current] { context.stroke(path(stroke), with: .color(.black), style: Self.style) }
        }
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { current.append($0.location) }
            .onEnded { _ in strokes.append(current); current = [] })
    }

    private static let style = StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round)

    private func path(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() { path.addLine(to: point) }
        return path
    }

    /// The strokes on a transparent background, cropped to what was drawn.
    private func render() -> NSImage? {
        let all = strokes.flatMap { $0 }
        guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(),
              let minY = all.map(\.y).min(), let maxY = all.map(\.y).max() else { return nil }
        let crop = CGRect(x: minX - 6, y: minY - 6, width: maxX - minX + 12, height: maxY - minY + 12)
        let renderer = ImageRenderer(content:
            Canvas { context, _ in
                context.translateBy(x: -crop.minX, y: -crop.minY)
                for stroke in strokes { context.stroke(path(stroke), with: .color(.black), style: Self.style) }
            }
            .frame(width: crop.width, height: crop.height)
        )
        renderer.scale = 3
        return renderer.nsImage
    }
}
