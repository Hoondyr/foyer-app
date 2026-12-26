import Core
import PortainerCore
import SharedUI
import SwiftUI
import UIKit

/// The compose file and variables of a stack, or of a new one (with a name).
/// A swipe down never throws away an edit, and Cancel asks first.
struct StackEditorScreen: View {
    @State var model: StackEditorModel
    /// Called after a deploy: the new stack when one was created.
    let onDone: @MainActor (PortainerStack?) async -> Void

    @Environment(FeedbackCenter.self) private var feedback
    @Environment(\.dismiss) private var dismiss
    @State private var confirmCancel = false
    @State private var deploying = false
    @State private var showVariables = false
    /// Asking Portainer whether the stack changed since the editor opened.
    @State private var checking = false
    @State private var confirmOverwrite = false
    /// A deploy is on its way: no second one, and no Cancel, until Portainer answers.
    @State private var saving = false

    init(model: StackEditorModel, onDone: @escaping @MainActor (PortainerStack?) async -> Void) {
        _model = State(initialValue: model)
        self.onDone = onDone
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                if model.isCreating {
                    VStack(alignment: .leading, spacing: 4) {
                        TextField("Name", text: $model.name)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.body.monospaced())
                        if !model.name.isEmpty, let problem = model.nameProblem {
                            ProblemText(problem)
                        }
                    }
                    .padding()
                    Divider()
                }
                // A row above the editor, not a bottom toolbar (guidelines §1).
                HStack {
                    Button("Variables (\(model.variables.count))", systemImage: "list.bullet.rectangle") { showVariables = true }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                Divider()
                CodeEditor(text: $model.file)
                if let problem = model.variablesProblem {
                    ProblemText(problem).padding()
                }
            }
            .navigationTitle(model.isCreating ? "Create Stack" : model.stack?.name ?? "Stack")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton {
                        if model.isDirty { confirmCancel = true } else { dismiss() }
                    }
                    .disabled(saving)
                    // Hung on Cancel, so the question points at it rather than the top of the screen.
                    .confirmationDialog("Discard your changes?", isPresented: $confirmCancel, titleVisibility: .visible) {
                        Button("Discard Changes", role: .destructive) { dismiss() }
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button(model.isCreating ? "Deploy" : "Update the Stack") {
                            if model.isCreating {
                                Task { await create() }
                            } else {
                                Task { await checkThenDeploy() }
                            }
                        }
                        .disabled(checking || !model.canSave || (!model.isCreating && !model.isDirty))
                        .confirmationDialog("Overwrite the changes made in Portainer?", isPresented: $confirmOverwrite, titleVisibility: .visible) {
                            Button("Overwrite", role: .destructive) { deploying = true }
                            Button("Keep Editing", role: .cancel) {}
                        } message: {
                            Text("This stack was changed there after you opened it here. To see those changes, copy what you need, close the editor and open it again.")
                        }
                    }
                }
            }
            .navigationDestination(isPresented: $showVariables) {
                VariablesScreen(variables: $model.variables, problem: model.variablesProblem)
            }
            .sheet(isPresented: $deploying) {
                StackDeploySheet(title: "Update \(model.stack?.name ?? "Stack")", actionTitle: "Update the Stack", options: model.defaultOptions) { options in
                    await update(options)
                }
            }
            .feedbackBanner()
        }
        .interactiveDismissDisabled(model.isDirty || saving)
    }

    /// Asks before undoing an edit made in Portainer meanwhile, then shows the deploy options.
    private func checkThenDeploy() async {
        checking = true
        defer { checking = false }
        do throws(APIError) {
            if try await model.changedInPortainer() { confirmOverwrite = true } else { deploying = true }
        } catch {
            if error != .cancelled { feedback.fail(error) }
        }
    }

    private func update(_ options: StackDeployOptions) async {
        let name = model.stack?.name ?? "stack"
        saving = true
        defer { saving = false }
        let saved = await feedback.run("Updating \(name)", success: "Updated \(name)") { () async throws(APIError) in
            try await model.save(options: options)
        }
        if saved {
            dismiss()
            await onDone(nil)
        }
    }

    private func create() async {
        let name = model.name
        saving = true
        defer { saving = false }
        var created: PortainerStack?
        let ok = await feedback.run("Deploying \(name)", success: "Deployed \(name)") { () async throws(APIError) in
            created = try await model.create()
        }
        if ok {
            dismiss()
            await onDone(created)
        }
    }
}

/// A problem with what was typed, in red with an X.
struct ProblemText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label(text, systemImage: "xmark.circle.fill")
            .font(.footnote)
            .foregroundStyle(.red)
    }
}

/// A stack's environment variables as name and value rows.
struct VariablesScreen: View {
    @Binding var variables: [StackVariable]
    let problem: String?

    var body: some View {
        List {
            Section {
                ForEach(variables.indices, id: \.self) { index in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            TextField("Name", text: field(index, \.name))
                                .font(.body.monospaced())
                            TextField("Value", text: field(index, \.value))
                                .font(.footnote.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        Button("Remove", systemImage: "minus.circle.fill") {
                            if variables.indices.contains(index) { variables.remove(at: index) }
                        }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.red)
                        .buttonStyle(.borderless)
                    }
                }
                Button("Add Variable", systemImage: "plus") {
                    variables.append(StackVariable(name: "", value: ""))
                }
            } footer: {
                if let problem { ProblemText(problem) }
            }
        }
        .navigationTitle("Variables")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// A binding that stays safe while a row is being removed.
    private func field(_ index: Int, _ path: WritableKeyPath<StackVariable, String>) -> Binding<String> {
        Binding(
            get: { variables.indices.contains(index) ? variables[index][keyPath: path] : "" },
            set: { if variables.indices.contains(index) { variables[index][keyPath: path] = $0 } }
        )
    }
}

/// A plain monospaced text view for compose files: no autocorrect, capitals, smart quotes
/// or smart dashes, which would break YAML.
struct CodeEditor: UIViewRepresentable {
    @Binding var text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
        view.adjustsFontForContentSizeCategory = true
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.keyboardType = .asciiCapable
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        view.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        view.backgroundColor = .clear
        view.delegate = context.coordinator
        view.text = text
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func textViewDidChange(_ textView: UITextView) {
            text.wrappedValue = textView.text
        }
    }
}
