import EventKit
import SwiftUI

#if !DAYMARK_BENCHMARK
    @main
#endif
struct DaymarkApp: App {
    @State private var plan = Planner.shared

    init() {
        if !CommandLine.arguments.contains("--demo") {
            AlertActions.prepare()
            #if os(iOS)
                WatchLink.shared.start()
            #endif
        }
    }

    var body: some Scene {
        #if os(macOS)
            Window("Daymark", id: "main") {
                Root().environment(plan).frame(minWidth: 720, minHeight: 610)
            }
            .defaultSize(width: 1280, height: 840)
            .windowToolbarStyle(.unified(showsTitle: false))
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("New Event") { plan.create() }.keyboardShortcut("n")
                    Button("New Task") { plan.create(task: true) }.keyboardShortcut("k")
                    Button("Calendars…") { plan.showCalendars = true }.keyboardShortcut(",")
                    Button("Refresh") { Task { await plan.reload(refresh: true) } }.keyboardShortcut("r").disabled(
                        plan.loading || plan.refreshing)
                }
                CommandGroup(replacing: .printItem) {
                    Button("Print Schedule…") { plan.showPrint = true }.keyboardShortcut("p")
                }
                CommandMenu("Calendar Sets") {
                    Button("All Calendars") { plan.change { $0.hidden.removeAll() } }
                        .keyboardShortcut("1", modifiers: .control)
                    ForEach(Array(plan.library.sets.keys.sorted().prefix(8).enumerated()), id: \.element) {
                        index, name in
                        Button(name) { plan.applySet(name) }
                            .keyboardShortcut(KeyEquivalent(Character(String(index + 2))), modifiers: .control)
                    }
                }
                CommandMenu("Navigate") {
                    Button("Today") { plan.today() }.keyboardShortcut("t")
                    Button("Openings…") { plan.showOpenings = true }
                    Button("Go to Date…") { plan.showDate = true }.keyboardShortcut("g")
                    Button("Tasks") { plan.showTasks.toggle() }.keyboardShortcut("t", modifiers: [.command, .shift])
                    Button("Previous") { plan.step(-1) }.keyboardShortcut(.leftArrow)
                    Button("Next") { plan.step(1) }.keyboardShortcut(.rightArrow)
                    Divider()
                    ForEach(Array(Mode.allCases.enumerated()), id: \.offset) { i, mode in
                        Button(mode.rawValue) { plan.mode = mode }.keyboardShortcut(
                            KeyEquivalent(Character(String(i + 1))))
                    }
                }
            }
            MenuBarExtra("Daymark", systemImage: "calendar") {
                MiniWindow().environment(plan)
            }.menuBarExtraStyle(.window)
        #else
            WindowGroup { Root().environment(plan) }
        #endif
    }
}

struct Root: View {
    @Environment(Planner.self) private var plan
    @Environment(\.scenePhase) private var phase
    var body: some View {
        @Bindable var plan = plan
        Group {
            #if os(macOS)
                Desktop()
            #else
                Mobile()
            #endif
        }
        .task {
            #if os(macOS)
                plan.updateDock()
            #endif
            await plan.refreshFocus()
            await plan.reload(refresh: true)
        }
        .task(id: phase) { if phase == .active { await plan.syncInForeground() } }
        #if os(iOS)
            .task(id: phase) {
                guard phase == .active && !plan.demo else { return }
                while !Task.isCancelled {
                    plan.updateLiveActivity()
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                }
            }
        #endif
        .onOpenURL { url in Task { await plan.handle(url) } }
        .sheet(isPresented: $plan.showPrint) {
            PrintSchedule(start: plan.printRange.start, through: plan.c.add(-1, to: plan.printRange.end))
        }
        .sheet(isPresented: $plan.showOpenings) { Openings(date: max(plan.date, plan.c.startOfDay(for: .now))) }
        .sheet(isPresented: $plan.showDate) { GoToDate(date: plan.date) }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            #if os(macOS)
                plan.updateDock()
            #endif
            if plan.c.isDateInYesterday(plan.date) { plan.today() }
            Task { await plan.reload() }
        }
        .onChange(of: phase) { _, value in
            if value == .active {
                Task {
                    await plan.refreshFocus()
                    await plan.reloadIfNeeded()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            plan.storeChanged()
        }
        .sheet(item: $plan.edit) { edit in Editor(edit) }
        .sheet(isPresented: $plan.showCalendars) { Calendars() }
        .alert("Daymark", isPresented: Binding(get: { plan.problem != nil }, set: { if !$0 { plan.problem = nil } }))
        {
            Button("OK") {}
        } message: {
            Text(plan.problem ?? "")
        }
    }
}

struct CanvasView: View {
    @Environment(Planner.self) private var plan
    var compact = false
    var body: some View {
        switch plan.mode {
        case .month: MonthGrid(compact: compact)
        case .day, .week: Schedule(compact: compact)
        case .quarter, .year: Overview(compact: compact)
        case .agenda: Agenda()
        case .tasks: Agenda(tasks: true)
        }
    }
}

struct AddButton: View {
    @Environment(Planner.self) private var plan
    var body: some View {
        Button("Add", systemImage: "plus") { plan.create(task: plan.mode == .tasks) }
            .labelStyle(.iconOnly)
            .contextMenu {
                Button("New Event") { plan.create() }
                Button("New Task") { plan.create(task: true) }
                ForEach(plan.library.templates) { item in Button(item.title) { plan.create(template: item) } }
            }
    }
}

#if os(macOS)
    struct Desktop: View {
        @Environment(Planner.self) private var plan
        @FocusState private var find: Bool
        @State private var compactWidth = false
        @State private var compactAgenda = false
        @State private var narrow = false
        private var compactPicker: Bool {
            // Agenda and Tasks add a sixth segment. Leave room for Search.
            plan.mode == .agenda || plan.mode == .tasks ? compactAgenda : compactWidth
        }
        var body: some View {
            @Bindable var plan = plan
            HStack(spacing: 0) {
                if (plan.sidebar && !narrow && ![Mode.agenda, .tasks].contains(plan.mode)) || !plan.query.isEmpty {
                    VStack(spacing: 0) {
                        MiniMonth()
                        Agenda(tasks: plan.tasksOnly, searching: !plan.query.isEmpty)
                        HStack {
                            Button("Calendars", systemImage: "slider.horizontal.3") { plan.showCalendars = true }
                                .labelStyle(.iconOnly)
                            Spacer()
                            SetPicker()
                            Spacer()
                            Button(
                                "Tasks", systemImage: plan.tasksOnly ? "checkmark.square.fill" : "checkmark.square"
                            ) {
                                plan.tasksOnly.toggle()
                            }.labelStyle(.iconOnly).foregroundStyle(plan.tasksOnly ? Color.cyan : .primary)
                        }.padding(12).background(Color(white: 0.13)).environment(\.colorScheme, .dark)
                    }.frame(width: 292).background(.regularMaterial)
                    Divider()
                }
                VStack(spacing: 0) {
                    HStack {
                        if plan.mode == .tasks {
                            Text("Tasks").font(.largeTitle.bold())
                        } else {
                            MonthTitle(date: plan.date, yearOnly: plan.mode == .year)
                        }
                        Spacer()
                        if plan.demo {
                            Text("Demo").foregroundStyle(.secondary)
                        } else if plan.snapshot.sources.isEmpty && (narrow || !plan.sidebar) {
                            Button("Connect Calendars") { plan.showCalendars = true }
                        }
                        SetPicker()
                    }.padding(.horizontal, 15).padding(.vertical, 10)
                    CanvasView()
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                if plan.showTasks {
                    Divider()
                    VStack(spacing: 0) {
                        HStack {
                            Text("Tasks").font(.headline)
                            Spacer()
                            Button("Add Task", systemImage: "plus") { plan.create(task: true) }.labelStyle(.iconOnly)
                            Button("Close", systemImage: "xmark") { plan.showTasks = false }.labelStyle(.iconOnly)
                        }.padding()
                        Agenda(tasks: true)
                    }.frame(width: 255)
                }
            }.background(.background)
                .onChange(of: plan.searchRequest) { _, _ in find = true }
                .background(
                    GeometryReader { proxy in
                        Color.clear.onChange(of: proxy.size.width, initial: true) { _, width in
                            compactAgenda = width < 960
                            if compactWidth != (width < 870) {
                                compactWidth = width < 870
                                narrow = compactWidth
                            }
                        }
                    }
                )
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button("Sidebar", systemImage: "sidebar.left") {
                            if narrow {
                                narrow = false
                                plan.sidebar = true
                            } else {
                                plan.sidebar.toggle()
                            }
                        }
                    }
                    ToolbarItem(placement: .navigation) { AddButton() }
                    ToolbarItemGroup(placement: .navigation) {
                        Button("Previous", systemImage: "chevron.left") { plan.step(-1) }
                        Button("Today") { plan.today() }
                        Button("Next", systemImage: "chevron.right") { plan.step(1) }
                    }
                    ToolbarItem(placement: .navigation) {
                        Button("Show Tasks", systemImage: plan.showTasks ? "checkmark.circle.fill" : "checkmark") {
                            plan.showTasks.toggle()
                        }
                    }
                    ToolbarItem(placement: .principal) {
                        if compactPicker {
                            Picker("View", selection: $plan.mode) {
                                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.pickerStyle(.menu).labelsHidden()
                        } else {
                            Picker("View", selection: $plan.mode) {
                                if plan.mode == .agenda || plan.mode == .tasks {
                                    Text(plan.mode.rawValue).tag(plan.mode)
                                }
                                ForEach([Mode.day, .week, .month, .quarter, .year], id: \.self) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }.pickerStyle(.segmented).labelsHidden()
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        HStack(spacing: 5) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            TextField("Search", text: $plan.query).textFieldStyle(.plain).focused($find)
                                .onExitCommand {
                                    plan.query = ""
                                    find = false
                                }
                            if !plan.query.isEmpty {
                                Button("Clear", systemImage: "xmark.circle.fill") { plan.query = "" }
                                    .buttonStyle(.plain).labelStyle(.iconOnly)
                            }
                        }.frame(width: 112).padding(.horizontal, 6)
                    }
                }.background(Button("Find") { find = true }.keyboardShortcut("f").hidden())
        }
    }

    struct MiniWindow: View {
        @Environment(Planner.self) private var plan
        @Environment(\.openWindow) private var openWindow
        @Environment(\.dismiss) private var dismiss
        var body: some View {
            VStack(spacing: 0) {
                TextField("Search", text: Bindable(plan).query).textFieldStyle(.roundedBorder).padding(.horizontal)
                    .padding(.top, 8)
                MiniMonth()
                JoinNow()
                Agenda(searching: !plan.query.isEmpty)
                HStack {
                    Button("Open Daymark", systemImage: "macwindow") { showMain() }.labelStyle(.iconOnly)
                    Spacer()
                    Button("Today") { plan.today() }
                    Spacer()
                    Button("Add", systemImage: "plus") {
                        showMain()
                        plan.create()
                    }.labelStyle(.iconOnly)
                }.padding()
            }.frame(width: 340, height: 565)
                .onAppear { Task { await plan.reloadIfNeeded() } }
                .onChange(of: plan.edit?.id) { _, id in if id != nil { showMain() } }
                .onChange(of: plan.showCalendars) { _, show in if show { showMain() } }
        }
        func showMain() {
            dismiss()
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
    }
#else
    struct Mobile: View {
        @Environment(Planner.self) private var plan
        @Environment(\.horizontalSizeClass) private var size
        @Environment(\.verticalSizeClass) private var verticalSize
        @State private var expanded = true
        @State private var searching = false
        @FocusState private var searchFocus: Bool
        var body: some View {
            @Bindable var plan = plan
            let compact = size == .compact
            let fullMonth = expanded && verticalSize != .compact
            VStack(spacing: 0) {
                HStack {
                    if plan.mode == .tasks && !searching {
                        Text("Tasks").font(.largeTitle.bold())
                    } else {
                        MonthTitle(date: plan.date, size: 31, yearOnly: plan.mode == .year)
                    }
                    Spacer()
                    Arrows(
                        mode: plan.mode == .agenda && fullMonth ? .month : plan.mode, today: true, compact: compact)
                }.padding(.horizontal, 16).frame(height: 52)
                if searching {
                    HStack {
                        TextField("Search events and tasks", text: $plan.query).textFieldStyle(.roundedBorder)
                            .focused($searchFocus).onAppear { searchFocus = true }
                        Button("Done") {
                            searching = false
                            plan.query = ""
                        }
                    }.padding(.horizontal).padding(.bottom, 10)
                    Agenda(searching: true)
                } else {
                    if plan.mode == .agenda {
                        MiniGrid(month: plan.date, ticker: !fullMonth, height: fullMonth ? 33 : 48)
                            .padding(.horizontal, 8)
                        Button {
                            expanded.toggle()
                        } label: {
                            Capsule().fill(.secondary.opacity(0.45)).frame(width: 42, height: 4)
                                .frame(maxWidth: .infinity).frame(height: 20).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Toggle full month")
                            .gesture(
                                DragGesture(minimumDistance: 8).onEnded { v in expanded = v.translation.height > 0 })
                    }
                    CanvasView(compact: compact)
                }
                HStack(spacing: 12) {
                    Menu {
                        Picker("View", selection: $plan.mode) {
                            ForEach(Mode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                        }
                        Button("Calendars", systemImage: "slider.horizontal.3") { plan.showCalendars = true }
                        Button("Go to Date", systemImage: "calendar") { plan.showDate = true }
                        Button("Refresh All", systemImage: "arrow.clockwise") {
                            Task { await plan.reload(refresh: true) }
                        }.disabled(plan.loading || plan.refreshing)
                        ForEach(plan.library.templates) { item in Button(item.title) { plan.create(template: item) } }
                    } label: {
                        Image(systemName: "line.3.horizontal").frame(width: 42, height: 44)
                    }.accessibilityLabel("Calendar view")
                    SetPicker().font(.subheadline.weight(.medium))
                    Spacer()
                    Button {
                        searching.toggle()
                        plan.query = ""
                    } label: {
                        Image(systemName: "magnifyingglass").frame(width: 42, height: 44)
                    }.accessibilityLabel("Search")
                    AddButton().frame(width: 44, height: 44)
                }.font(.title3).tint(.primary).padding(.horizontal, 12).padding(.vertical, 4)
                    .background(.regularMaterial)
            }
            .onChange(of: plan.searchRequest) { _, _ in
                searching = true
                searchFocus = true
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 32).onEnded { value in
                    let d = value.translation
                    if abs(d.width) > max(60, 2 * abs(d.height)) && !searching {
                        plan.step(
                            d.width < 0 ? 1 : -1, mode: plan.mode == .agenda && fullMonth ? .month : plan.mode,
                            compact: compact)
                    }
                })
        }
    }
#endif
