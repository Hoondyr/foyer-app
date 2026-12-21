import SSHCore
import SharedUI
import SwiftTerm
import SwiftUI
import UIKit

/// A terminal session full screen: the SwiftTerm view with the key bar, its connection state,
/// Reconnect, and the host key question.
public struct TerminalScreen: View {
    let session: TerminalSession
    /// Bumped on appear, so the view is taken back from a screen that showed it meanwhile.
    @State private var appearances = 0

    public init(session: TerminalSession) {
        self.session = session
    }

    public var body: some View {
        TerminalHost(session: session, appearances: appearances)
            .background(Color.black)
            .onAppear { appearances += 1 }
            .safeAreaInset(edge: .top, spacing: 0) {
                if session.state != .connected { status }
            }
            .navigationTitle(session.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                if session.isDisconnected {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Reconnect", systemImage: "arrow.clockwise") { session.connect() }
                    }
                }
            }
            .sheet(item: Binding(get: { session.question }, set: { if $0 == nil { session.answerHostKey(trust: false) } })) { question in
                HostKeySheet(question: question) { trust in session.answerHostKey(trust: trust) }
                    .interactiveDismissDisabled()
            }
    }

    @ViewBuilder private var status: some View {
        HStack(spacing: 8) {
            switch session.state {
            case .connecting:
                ProgressView()
                Text("Connecting to \(session.host)")
            case let .disconnected(reason):
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                Text(reason ?? "Disconnected").lineLimit(3)
                Spacer(minLength: 8)
                Button("Reconnect") { session.connect() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            case .connected:
                EmptyView()
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

/// Asks before trusting a host: its fingerprint on the first connect, or a red warning when
/// the key changed.
struct HostKeySheet: View {
    let question: HostKeyQuestion
    let answer: (Bool) -> Void

    var body: some View {
        NavigationStack {
            Form {
                if let previous = question.previous {
                    Section {
                        Label("The host key for \(question.host) changed", systemImage: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                            .font(.headline)
                        Text("This can mean the server was reinstalled, or that someone is pretending to be it. Only accept the new key if you know why it changed.")
                    }
                    fingerprintSection("Accepted Before", previous)
                    fingerprintSection("New Key", question.fingerprint)
                    Section {
                        Button("Accept New Key", role: .destructive) { answer(true) }
                    }
                } else {
                    Section {
                        Text("First connection to \(question.host). Check that this fingerprint is the server's before trusting it.")
                    }
                    fingerprintSection("SHA-256 Fingerprint", question.fingerprint)
                    Section {
                        Button("Trust and Connect") { answer(true) }
                    }
                }
            }
            .navigationTitle(question.previous == nil ? "New Host" : "Host Key Changed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton { answer(false) }
                }
            }
        }
    }

    private func fingerprintSection(_ title: String, _ value: String) -> some View {
        Section(title) {
            Text(value)
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
    }
}

/// Hosts the session's own SwiftTerm view, so it keeps its scrollback between screens. Pinch
/// changes the font size.
struct TerminalHost: UIViewRepresentable {
    let session: TerminalSession
    let appearances: Int

    func makeUIView(context: Context) -> TerminalContainer {
        TerminalContainer(session: session)
    }

    func updateUIView(_ container: TerminalContainer, context: Context) {
        container.adopt(session)
    }
}

@MainActor
final class TerminalContainer: UIView {
    private var session: TerminalSession

    init(session: TerminalSession) {
        self.session = session
        super.init(frame: .zero)
        backgroundColor = .black
        addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:))))
        adopt(session)
    }

    required init?(coder: NSCoder) { nil }

    func adopt(_ session: TerminalSession) {
        self.session = session
        let terminal = session.view
        guard terminal.superview !== self else { return }
        terminal.removeFromSuperview()
        terminal.frame = bounds
        terminal.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(terminal)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        // Another screen may have shown this session meanwhile.
        adopt(session)
        if !session.isDisconnected { _ = session.view.becomeFirstResponder() }
    }

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        guard pinch.state == .changed else { return }
        session.changeFontSize(by: pinch.scale)
        pinch.scale = 1
    }
}
