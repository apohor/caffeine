import SwiftUI
import SwiftData

struct BeansView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \BeanBag.createdAt, order: .reverse) private var allBeans: [BeanBag]
    @State private var showArchived = false
    @State private var editing: BeanBag?
    @State private var adding = false

    private var beans: [BeanBag] { allBeans.filter { showArchived || !$0.isArchived } }

    var body: some View {
        NavigationStack {
            List {
                ForEach(beans) { bean in
                    Button { editing = bean } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(bean.name).font(.headline).foregroundStyle(bean.isArchived ? .secondary : .primary)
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
                        if bean.isActive {
                            Button("Stop using") { bean.isActive = false; try? context.save() }.tint(.orange)
                        } else {
                            Button("Use") { makeActive(bean) }.tint(.green)
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(bean.isArchived ? "Unarchive" : "Archive") {
                            bean.isArchived.toggle()
                            if bean.isArchived { bean.isActive = false }
                            try? context.save()
                        }.tint(.gray)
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
                Menu("Options", systemImage: "ellipsis.circle") {
                    Toggle("Show archived", isOn: $showArchived)
                }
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
        for b in allBeans { b.isActive = false }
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
    @State private var defaultGrind = ""
    @State private var defaultRPM: Double?
    @State private var scanning = false
    @Environment(CoachModel.self) private var coach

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
                Section {
                    TextField("Grind setting", text: $defaultGrind)
                    HStack {
                        Text("Grinder speed")
                        Spacer()
                        TextField("RPM", value: $defaultRPM, format: .number.precision(.fractionLength(0...0)))
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 80)
                    }
                } header: {
                    Text("Usual grind for this bag")
                } footer: {
                    Text("New shots start with these when this bag is in use.")
                }
            }
            .navigationTitle(bean == nil ? "New beans" : "Edit beans")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .secondaryAction) {
                    Button("Scan a bag", systemImage: "text.viewfinder") { scanning = true }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: load)
            .sheet(isPresented: $scanning) {
                BeanScanView { read in
                    if !read.name.isEmpty { name = read.name }
                    if !read.roaster.isEmpty { roaster = read.roaster }
                    if !read.origin.isEmpty { origin = read.origin }
                    if !read.process.isEmpty { process = read.process }
                    if !read.roastLevel.isEmpty { roastLevel = read.roastLevel }
                    if !read.notes.isEmpty { notes = read.notes }
                    if let d = BeanScanView.date(read.roastDate) { hasRoastDate = true; roastDate = d }
                }
            }
        }
    }

    private func load() {
        guard let b = bean else { return }
        name = b.name; roaster = b.roaster; origin = b.origin; process = b.process; roastLevel = b.roastLevel; notes = b.notes
        defaultGrind = b.defaultGrind; defaultRPM = b.defaultGrindRPM
        if let d = b.roastDate { hasRoastDate = true; roastDate = d }
    }

    private func save() {
        let b = bean ?? BeanBag(name: name)
        b.name = name; b.roaster = roaster; b.origin = origin; b.process = process; b.roastLevel = roastLevel; b.notes = notes
        b.defaultGrind = defaultGrind; b.defaultGrindRPM = defaultRPM
        b.roastDate = hasRoastDate ? roastDate : nil
        onSave(b)
        dismiss()
    }
}
