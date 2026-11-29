import AppKit
import DecanterCore
import SwiftUI

struct LogConsoleView: View {
    @Environment(AppModel.self) private var model
    @State private var onlySelected = false
    @State private var follow = true

    private static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        let entries = filtered
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Label("Log", systemImage: "text.alignleft")
                    .font(.callout.weight(.semibold))
                Text("\(entries.count) line\(entries.count == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Toggle("Follow", isOn: $follow)
                    .toggleStyle(.checkbox)
                    .help("Keep the newest output in view")
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(model.logText, forType: .string)
                }
                .accessibilityLabel("Copy log")
                Button("Clear") { model.clearLog() }
                    .accessibilityLabel("Clear log")
            }
            .controlSize(.small)
            .buttonStyle(.borderless)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.bar)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(entries) { e in
                            LogLine(entry: e, time: Self.timeFormat.string(from: e.date))
                                .id(e.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                }
                .onChange(of: entries.last?.id) { _, last in
                    if follow, let last { proxy.scrollTo(last, anchor: .bottom) }
                }
                .onAppear { if let last = entries.last?.id { proxy.scrollTo(last, anchor: .bottom) } }
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Log console")
    }

    private var filtered: [LogEntry] { model.log }
}

struct LogLine: View {
    let entry: LogEntry
    let time: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(time).foregroundStyle(.tertiary)
            Text(entry.source)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 110, alignment: .leading)
            Text(entry.text.isEmpty ? " " : entry.text)
                .foregroundStyle(color)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 11, design: .monospaced))
    }

    private var color: Color {
        switch entry.stream {
        case .stdout: .primary
        case .stderr: .orange
        case .info: .accentColor
        }
    }
}
