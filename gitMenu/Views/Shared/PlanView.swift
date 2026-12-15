import SwiftUI

#if os(macOS)
private let leavingApp = NSApplication.willTerminateNotification
#else
private let leavingApp = UIApplication.didEnterBackgroundNotification
#endif

/// The to-do list and notes of one repository or app.
struct PlanView: View {
    let releases: ReleaseStore
    var repository: Repository?
    var appID: String?

    @State private var newTask = ""
    @FocusState private var isAdding: Bool

    private var plan: Plan { releases.plan(for: repository, appID: appID) }

    private func change(_ edit: (inout Plan) -> Void) {
        var changed = plan
        edit(&changed)
        releases.setPlan(changed, for: repository, appID: appID)
    }

    var body: some View {
        let done = plan.tasks.filter(\.isDone)

        SectionColumns {
            Section("To Do") {
                ForEach(plan.tasks.filter { !$0.isDone }) { row($0) }
                HStack {
                    Image(systemName: "plus.circle").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("New Task", text: $newTask, prompt: Text("New task"))
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .focused($isAdding)
                        .onSubmit(add)
                }
            }
            if !done.isEmpty {
                Section {
                    DisclosureGroup("Completed (\(done.count))") {
                        ForEach(done) { row($0) }
                        Button("Delete Completed Tasks", role: .destructive) {
                            change { $0.tasks.removeAll(where: \.isDone) }
                        }
                    }
                }
            }
            Section("Plan") {
                TextEditor(text: Binding(get: { plan.notes }, set: { text in change { $0.notes = text } }))
                    .font(.body)
                    .frame(minHeight: 200)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel("Plan notes")
            }
        }
        .onDisappear { releases.flushPlans() }
        .onReceive(NotificationCenter.default.publisher(for: leavingApp)) { _ in releases.flushPlans() }
    }

    private func add() {
        let title = newTask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        change { $0.tasks.append(PlanTask(title: title)) }
        newTask = ""
        // Ready for the next one.
        isAdding = true
    }

    private func row(_ task: PlanTask) -> some View {
        HStack {
            Button {
                edit(task) { $0.isDone.toggle() }
            } label: {
                Label(task.isDone ? "Reopen" : "Complete", systemImage: task.isDone ? "checkmark.circle.fill" : "circle")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(task.isDone ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.borderless)
            .touchTarget()
            TextField("Task", text: Binding(get: { task.title }, set: { title in edit(task) { $0.title = title } }), axis: .vertical)
                .labelsHidden()
                .textFieldStyle(.plain)
                .strikethrough(task.isDone)
            Menu {
                Menu("Priority") { ForEach(WorkPriority.allCases, id: \.self) { value in Button(value.title) { edit(task) { $0.triage.priority = value } } } }
                Menu("Impact") { ForEach(WorkImpact.allCases, id: \.self) { value in Button(value.title) { edit(task) { $0.triage.impact = value } } } }
                Menu("Effort") { ForEach(WorkEffort.allCases, id: \.self) { value in Button(value.title) { edit(task) { $0.triage.effort = value } } } }
                Button("Clear Triage") { edit(task) { $0.triage = WorkTriage() } }
            } label: {
                Text(task.triage.priority.title).font(.caption).foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Button("Delete Task", systemImage: "trash") { delete(task) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .touchTarget()
                .foregroundStyle(.secondary)
        }
        .contextMenu {
            Button("Move to Top", systemImage: "arrow.up.to.line") {
                change { plan in
                    guard let index = plan.tasks.firstIndex(where: { $0.id == task.id }) else { return }
                    plan.tasks.insert(plan.tasks.remove(at: index), at: 0)
                }
            }
            Button("Delete Task", systemImage: "trash", role: .destructive) { delete(task) }
        }
    }

    private func edit(_ task: PlanTask, _ edit: (inout PlanTask) -> Void) {
        change { plan in
            guard let index = plan.tasks.firstIndex(where: { $0.id == task.id }) else { return }
            edit(&plan.tasks[index])
        }
    }

    private func delete(_ task: PlanTask) {
        change { $0.tasks.removeAll { $0.id == task.id } }
    }
}
