import Core
import LibraryManagerCore
import SwiftUI
import UIKit

extension View {
    /// Asks before files are deleted from disk, naming each one.
    public func fileDeleteConfirmation(_ prompt: Binding<FileDeletePrompt?>, delete: @escaping ([Int]) -> Void) -> some View {
        confirmationDialog(
            prompt.wrappedValue?.title ?? "",
            isPresented: Binding(get: { prompt.wrappedValue != nil }, set: { if !$0 { prompt.wrappedValue = nil } }),
            titleVisibility: .visible,
            presenting: prompt.wrappedValue
        ) { current in
            Button("Delete", role: .destructive) { delete(current.ids) }
            Button("Cancel", role: .cancel) {}
        } message: { current in
            Text(current.message)
        }
    }
}

/// The long-press actions for a file.
public struct FileContextMenu: View {
    let file: MediaFile
    let edit: (() -> Void)?
    let delete: () -> Void

    public init(file: MediaFile, edit: (() -> Void)? = nil, delete: @escaping () -> Void) {
        self.file = file
        self.edit = edit
        self.delete = delete
    }

    public var body: some View {
        if let edit {
            Button("Edit", systemImage: "pencil", action: edit)
        }
        if let path = file.path ?? file.relativePath {
            Button("Copy Path", systemImage: "doc.on.doc") { UIPasteboard.general.string = path }
        }
        Button("Delete", systemImage: "trash", role: .destructive, action: delete)
    }
}
