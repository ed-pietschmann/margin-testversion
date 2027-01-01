import SwiftUI

/// Downloads at the bottom of the sidebar. Hidden while there are none.
struct DownloadsSectionView: View {
    let manager: DownloadManager

    var body: some View {
        if !manager.items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    SectionLabel(String(localized: "Downloads"))
                    Spacer()
                    if manager.items.contains(where: { !$0.isRunning }) {
                        Button {
                            manager.clearInactive()
                        } label: {
                            Text("Leeren").font(Theme.font(11, weight: .medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                        .help(String(localized: "Abgeschlossene Downloads aus der Liste entfernen"))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 6)

                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(manager.items) { item in
                            DownloadRowView(item: item, manager: manager)
                        }
                    }
                }
                .scrollIndicators(.never)
                .padding(.horizontal, 10)
                .frame(maxHeight: 176)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, 6)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

private struct DownloadRowView: View {
    let item: DownloadManager.Item
    let manager: DownloadManager

    @State private var isHovering = false

    private var accent: Color { item.isPrivate ? Theme.tor : Theme.accent }

    var body: some View {
        HStack(spacing: 10) {
            icon.frame(width: 16)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.filename)
                    .font(Theme.font(12, weight: .medium))
                    .foregroundStyle(item.state == .finished ? Theme.label : Theme.secondaryLabel)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(Theme.font(10))
                    .monospacedDigit()
                    .foregroundStyle(isFailed ? Theme.warning : Theme.tertiaryLabel)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if isHovering || item.isRunning {
                actionButton
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: 40)
        .background(
            RoundedRectangle(cornerRadius: Theme.controlRadius)
                .fill(isHovering ? Theme.hoverFill : .clear)
        )
        .overlay(alignment: .bottomLeading) {
            if item.isRunning {
                GeometryReader { proxy in
                    Capsule()
                        .fill(accent)
                        .frame(width: proxy.size.width * max(0.03, item.fractionCompleted))
                        .animation(.easeOut(duration: 0.25), value: item.fractionCompleted)
                }
                .frame(height: 2)
                .padding(.horizontal, 8)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Theme.controlRadius))
        .onHover { isHovering = $0 }
        .onTapGesture(count: 2) { manager.reveal(item) }
        .contextMenu {
            if item.state == .finished {
                Button("Im Finder zeigen") { manager.reveal(item) }
            }
            if item.isRunning {
                Button("Abbrechen") { manager.cancel(item) }
            } else {
                Button("Aus Liste entfernen") { manager.remove(item) }
            }
        }
        .help(item.destination?.path ?? item.filename)
    }

    @ViewBuilder
    private var actionButton: some View {
        if item.isRunning {
            Button { manager.cancel(item) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
            }
            .buttonStyle(ChromeButtonStyle())
            .frame(width: 22, height: 22)
            .help(String(localized: "Download abbrechen"))
        } else if item.state == .finished {
            Button { manager.reveal(item) } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .medium))
            }
            .buttonStyle(ChromeButtonStyle())
            .frame(width: 22, height: 22)
            .help(String(localized: "Im Finder zeigen"))
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch item.state {
        case .running:
            Image(systemName: "arrow.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(accent)
        case .finished:
            Image(systemName: "doc")
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryLabel)
        case .failed:
            Image(systemName: "exclamationmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.warning)
        case .cancelled:
            Image(systemName: "minus")
                .font(.system(size: 11))
                .foregroundStyle(Theme.tertiaryLabel)
        }
    }

    private var isFailed: Bool {
        if case .failed = item.state { return true }
        return false
    }

    private var detail: String {
        let received = ByteCountFormatter.string(fromByteCount: item.receivedBytes, countStyle: .file)
        let total = item.totalBytes > 0
            ? ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file)
            : nil
        switch item.state {
        case .running:
            if let total {
                return "\(Int(item.fractionCompleted * 100)) % · \(received) / \(total)"
            }
            return received
        case .finished:
            return String(localized: "Fertig · \(total ?? received)")
        case .failed(let message):
            return message
        case .cancelled:
            return String(localized: "Abgebrochen")
        }
    }
}
