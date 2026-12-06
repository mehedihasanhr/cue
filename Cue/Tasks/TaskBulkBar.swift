import SwiftUI

/// The bar at the foot of the task page while tasks are picked: how many, and what can
/// be done to all of them at once — status, priority, assignee (an organization's
/// tasks), project, archive and delete. ⎋ or its ✕ lets them go.
struct TaskBulkBar: View {
    let store: TaskStore
    /// The tasks picked, as they are now.
    let tasks: [TaskItem]
    /// How many tasks the page shows, for "Select all".
    let total: Int
    @Environment(TaskDashboardModel.self) private var model
    @State private var assigning = false

    var body: some View {
        HStack(spacing: 2) {
            Text(tasks.count == 1 ? "1 selected" : "\(tasks.count) selected")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(NotionStyle.accent)
                .monospacedDigit()
                .padding(.leading, 10)
                .padding(.trailing, 4)
                .fixedSize()
            if tasks.count < total {
                action("Select all \(total)", symbol: nil, help: "Select every task on this page (⌘A)") { model.selectAll() }
            }
            divider
            // Labelled while they fit; icons when the page is narrow.
            ViewThatFits(in: .horizontal) {
                actions(labelled: true)
                actions(labelled: false)
            }
            divider
            NotionIconButton(symbol: "xmark", help: "Unselect all (⎋)", size: 12, tint: NotionStyle.secondary) { model.clearSelection() }
                .padding(.trailing, 4)
        }
        .frame(height: 40)
        .background(NotionStyle.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(NotionStyle.divider))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .fixedSize(horizontal: false, vertical: true)
        // Its own clicks are its own: the page under it would let go of the selection.
        .contentShape(Rectangle())
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(tasks.count) tasks selected")
    }

    private func actions(labelled: Bool) -> some View {
        HStack(spacing: 2) {
            menu("Status", symbol: "circle.dotted", labelled: labelled) {
                ForEach(TaskStatus.allCases, id: \.self) { status in
                    Button { change { store.setStatus(status, for: $0) } only: { $0.status != status } } label: {
                        Label(status.title, systemImage: status.symbol)
                    }
                    .disabled(tasks.allSatisfy { $0.status == status })
                }
            }
            menu("Priority", symbol: "flag", labelled: labelled) {
                ForEach(TaskPriority.allCases, id: \.self) { priority in
                    Button { change { store.setPriority(priority, for: $0) } only: { $0.priority != priority } } label: {
                        Label(priority.title, systemImage: priority.symbol)
                    }
                    .disabled(tasks.allSatisfy { $0.priority == priority })
                }
            }
            if canAssign {
                action("Assignee", symbol: "person", labelled: labelled, help: "Assign every task picked to someone") { assigning = true }
                    .popover(isPresented: $assigning, arrowEdge: .top) {
                        AssigneePicker(store: store, tasks: tasks) { assigning = false }
                    }
            }
            menu("Move to", symbol: "folder", labelled: labelled) {
                Button("No project") { store.move(tasks, to: nil) }
                    .disabled(tasks.allSatisfy { $0.projectID == nil })
                if !store.projects.isEmpty { Divider() }
                ForEach(store.projects.sorted { path($0).localizedStandardCompare(path($1)) == .orderedAscending }) { project in
                    Button(path(project)) { store.move(tasks, to: project.id) }
                        .disabled(tasks.allSatisfy { $0.projectID == project.id })
                }
            }
            let archived = tasks.allSatisfy(\.isArchived)
            action(archived ? "Unarchive" : "Archive", symbol: archived ? "tray.and.arrow.up" : "archivebox", labelled: labelled,
                   help: archived ? "Bring the tasks picked back" : "Archive the tasks picked") {
                archive(!archived)
            }
            action("Delete", symbol: "trash", labelled: labelled, tint: NotionColor.red.text, help: "Delete the tasks picked (⌘⌫)") {
                model.pendingDeletion = .tasks(tasks)
            }
        }
        .fixedSize()
    }

    /// Assignees are an organization's, so only tasks of one organization can be given one together.
    private var canAssign: Bool {
        guard let agency = store.agencyID(of: tasks[0]) else { return false }
        return tasks.allSatisfy { store.isOrgTask($0) && store.agencyID(of: $0) == agency }
    }

    private func path(_ project: TaskProject) -> String {
        store.path(to: project.id).map(\.name).joined(separator: " › ")
    }

    /// One change to every task picked that it would change, animated as one.
    private func change(_ apply: (TaskItem) -> Void, only wanted: (TaskItem) -> Bool) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
            tasks.filter(wanted).forEach(apply)
        }
    }

    private func archive(_ archived: Bool) {
        let changed = tasks.filter { $0.isArchived != archived }
        withAnimation(.easeOut(duration: 0.2)) { changed.forEach { store.setArchived(archived, for: $0) } }
        let count = changed.count == 1 ? "1 task" : "\(changed.count) tasks"
        FeedbackHUD.show(archived ? "\(count) archived" : "\(count) back", symbol: archived ? "archivebox" : "tray.and.arrow.up",
                         subtitle: archived ? "They're under Archived" : nil)
    }

    private var divider: some View {
        Rectangle().fill(NotionStyle.divider).frame(width: 1, height: 20).padding(.horizontal, 4)
    }

    private func label(_ title: String, symbol: String?, labelled: Bool, tint: Color = NotionStyle.text) -> some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12)) }
            if labelled || symbol == nil { Text(title).font(.system(size: 13)) }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .frame(height: 28)
        .fixedSize()
        .contentShape(Rectangle())
    }

    private func action(_ title: String, symbol: String?, labelled: Bool = true, tint: Color = NotionStyle.text, help: String,
                        _ run: @escaping () -> Void) -> some View {
        Button(action: run) { label(title, symbol: symbol, labelled: labelled, tint: tint) }
            .buttonStyle(NotionHoverStyle())
            .help(help)
            .accessibilityLabel(title)
    }

    private func menu(_ title: String, symbol: String, labelled: Bool, @ViewBuilder items: () -> some View) -> some View {
        Menu { items() } label: { label(title, symbol: symbol, labelled: labelled) }
            .menuStyle(.button)
            .buttonStyle(NotionHoverStyle())
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Set \(title.lowercased()) for every task picked")
            .accessibilityLabel(title)
    }
}
