import SwiftUI

struct AgentPane: View {
    @ObservedObject var chat: AgentChat
    @ObservedObject var settings: AgentSettings
    let hasLoadSample: Bool
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            advice
            transcript
            Divider()
            composer
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            Image(systemName: "sparkles").foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text((chat.activeAgent ?? settings.agent).title).font(.headline)
                if !chat.model.isEmpty {
                    Text(chat.model).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Button("New Chat", systemImage: "square.and.pencil", action: chat.reset)
                .labelStyle(.iconOnly)
                .help("New Chat")
                .disabled(chat.activeAgent == nil && chat.messages.isEmpty && chat.error == nil)
            Button("Close AI Agent", systemImage: "sidebar.right", action: close)
                .labelStyle(.iconOnly)
                .help("Close AI Agent")
        }
        .padding(12)
    }

    private var advice: some View {
        VStack(alignment: .leading, spacing: 10) {
            if chat.messages.isEmpty {
                Text("Ask about the current load or start with Load Advice.")
                    .foregroundStyle(.secondary)
            }
            Button("Load Advice", systemImage: "waveform.path", action: chat.askForAdvice)
                .disabled(!hasLoadSample || chat.isWaiting)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
    }

    private var transcript: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(chat.messages, content: messageView)
                    if let error = chat.error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.orange)
                            .textSelection(.enabled)
                    }
                    if chat.isWaiting {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(chat.isStarting ? "Starting agent…" : "Responding…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Color.clear.frame(height: 1).id("chat-end")
                }
                .padding(12)
            }
            .onChange(of: chat.messages) { _, _ in scroll.scrollTo("chat-end", anchor: .bottom) }
            .onChange(of: chat.isWaiting) { _, _ in scroll.scrollTo("chat-end", anchor: .bottom) }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Ask about this Mac…", text: $chat.draft, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...3)
            HStack {
                if let usage = chat.usage {
                    Text(usage).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if chat.isWaiting {
                    Button("Stop", systemImage: "stop.fill", action: chat.interrupt)
                } else {
                    Button("Send", systemImage: "arrow.up", action: chat.sendDraft)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(12)
    }

    @ViewBuilder
    private func messageView(_ message: AgentChat.Message) -> some View {
        switch message.kind {
        case "thinking":
            DisclosureGroup("Thinking") {
                ChatMarkdownView(source: message.text).equatable()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        case "activity", "note":
            Label(message.text, systemImage: message.kind == "activity" ? "gearshape" : "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        default:
            let isUser = message.kind == "user"
            VStack(alignment: .leading, spacing: 4) {
                Text(isUser ? "You" : (chat.activeAgent ?? settings.agent).title)
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ChatMarkdownView(source: message.text).equatable()
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isUser ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
