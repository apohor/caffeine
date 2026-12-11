import SwiftUI
import SwiftData

struct BeansView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \BeanBag.createdAt, order: .reverse) private var beans: [BeanBag]
    @State private var editing: BeanBag?
    @State private var adding = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(beans) { bean in
                    Button { editing = bean } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(bean.name).font(.headline)
                                Text([bean.roaster, bean.origin].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                                if let d = bean.daysOffRoast {
                                    Text("\(d) days off roast").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if bean.isActive { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
                        }
                    }
                    .foregroundStyle(.primary)
                    .swipeActions(edge: .leading) {
                        Button("Use") { makeActive(bean) }.tint(.green)
                    }
                }
                .onDelete { idx in
                    for i in idx { context.delete(beans[i]) }
                    try? context.save()
                }
            }
            .overlay {
                if beans.isEmpty {
                    ContentUnavailableView("No beans yet", systemImage: "leaf",
                                           description: Text("Add the bag you're brewing and it goes on every new shot."))
                }
            }
            .navigationTitle("Beans")
            .toolbar {
                Button("Add", systemImage: "plus") { adding = true }
            }
            .sheet(isPresented: $adding) {
                BeanEditView(bean: nil) { new in
                    context.insert(new)
                    makeActive(new)
                }
            }
            .sheet(item: $editing) { bean in
                BeanEditView(bean: bean) { _ in try? context.save() }
            }
        }
    }

    private func makeActive(_ bean: BeanBag) {
        for b in beans { b.isActive = false }
        bean.isActive = true
        try? context.save()
    }
}

struct BeanEditView: View {
    let bean: BeanBag?
    let onSave: (BeanBag) -> Void

    init(bean: BeanBag?, onSave: @escaping (BeanBag) -> Void) {
        self.bean = bean
        self.onSave = onSave
    }
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var roaster = ""
    @State private var origin = ""
    @State private var process = ""
    @State private var roastLevel = ""
    @State private var hasRoastDate = false
    @State private var roastDate = Date()
    @State private var notes = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                TextField("Roaster", text: $roaster)
                TextField("Origin", text: $origin)
                TextField("Process", text: $process)
                TextField("Roast level", text: $roastLevel)
                Toggle("Roast date", isOn: $hasRoastDate)
                if hasRoastDate {
                    DatePicker("Roasted on", selection: $roastDate, in: ...Date(), displayedComponents: .date)
                }
                TextField("Tasting notes", text: $notes, axis: .vertical)
            }
            .navigationTitle(bean == nil ? "New beans" : "Edit beans")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard let b = bean else { return }
        name = b.name; roaster = b.roaster; origin = b.origin; process = b.process; roastLevel = b.roastLevel; notes = b.notes
        if let d = b.roastDate { hasRoastDate = true; roastDate = d }
    }

    private func save() {
        let b = bean ?? BeanBag(name: name)
        b.name = name; b.roaster = roaster; b.origin = origin; b.process = process; b.roastLevel = roastLevel; b.notes = notes
        b.roastDate = hasRoastDate ? roastDate : nil
        onSave(b)
        dismiss()
    }
}
