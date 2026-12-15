import SwiftUI

struct ItemActions: View {
    @Environment(Planner.self) private var plan
    let item: Entry

    var body: some View {
        let hidden = plan.library.hiddenItems?.contains(item.id) == true
        let source = plan.source(item)
        Button("Details", systemImage: "info.circle") { plan.open(item) }
        Button("Duplicate", systemImage: "plus.square.on.square") {
            var copy = item.singleCopy()
            if !source.writable { copy.calendar = plan.destination(task: copy.task) }
            plan.edit = Edit(item: copy)
        }
        if let meeting = item.meeting { Link("Join via " + meeting.name, destination: meeting.url) }
        if source.writable && !item.isTodoist {
            let targets = plan.sources.filter {
                $0.id != source.id && $0.local == source.local && $0.task == item.task && $0.writable
                    && !$0.id.hasPrefix("todoist:")
            }
            if !targets.isEmpty {
                Menu(item.frequency == .none ? "Move to" : "Move Entire Series to") {
                    ForEach(targets) { target in
                        Button(target.title + " · " + target.account) {
                            plan.open(item)
                            plan.edit?.item.calendar = target.id
                        }
                    }
                }
            }
        }
        if item.canResize && source.writable {
            Menu("Duration") {
                ForEach([15, 30, 45, 60, 90, 120], id: \.self) { duration in
                    Button("\(duration) min") {
                        var changed = item
                        changed.end = item.start.addingTimeInterval(Double(duration * 60))
                        plan.edit = Edit(item: changed, original: item)
                    }
                }
            }
        }
        Button(hidden ? "Unhide Item" : "Hide Item", systemImage: hidden ? "eye" : "eye.slash") {
            plan.setHidden(item, hidden: !hidden)
        }
        if source.writable {
            Button(
                item.frequency == .none ? "Delete…" : "Delete Entire Series…", systemImage: "trash",
                role: .destructive
            ) {
                plan.open(item)
                plan.edit?.requestDeletion = true
            }
        }
    }
}

#if os(macOS)
    struct ResizeHandles: View {
        @Environment(Planner.self) private var plan
        let entry: Entry
        let day: Date
        let hour: CGFloat
        let color: Color
        @State private var hovering = false
        @GestureState private var preview: Entry?

        var body: some View {
            GeometryReader { proxy in
                let h = proxy.size.height
                ZStack(alignment: .top) {
                    if entry.start >= day { handle(start: true).offset(y: -2) }
                    if entry.end <= plan.c.add(1, to: day) { handle(start: false).offset(y: h - 6) }
                    if let preview {
                        let top = preview.start.timeIntervalSince(entry.start) / 3600 * hour
                        let bottom = preview.end.timeIntervalSince(entry.end) / 3600 * hour
                        RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.25)).stroke(color, lineWidth: 1.5)
                            .frame(height: max(8, h + bottom - top))
                            .overlay {
                                Text(
                                    preview.start.formatted(date: .omitted, time: .shortened) + " – "
                                        + preview.end.formatted(date: .omitted, time: .shortened)
                                )
                                .font(.caption2.bold()).lineLimit(1).minimumScaleFactor(0.65)
                                .padding(2).background(.regularMaterial, in: Capsule())
                            }.offset(y: top).allowsHitTesting(false)
                    }
                }.frame(width: proxy.size.width, height: h, alignment: .top)
            }.onHover { hovering = $0 }
        }

        private func handle(start: Bool) -> some View {
            Capsule().fill(color).frame(width: 20, height: 3)
                .opacity(hovering || preview != nil ? 1 : 0)
                .frame(maxWidth: .infinity, minHeight: 8).contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .updating($preview) { value, state, _ in
                            state = entry.resizing(
                                start: start, quarters: Int((value.translation.height * 4 / hour).rounded()))
                        }
                        .onEnded { value in
                            let changed = entry.resizing(
                                start: start, quarters: Int((value.translation.height * 4 / hour).rounded()))
                            if changed != entry { plan.edit = Edit(item: changed, original: entry) }
                        }
                )
                .help(start ? "Drag to change start" : "Drag to change end")
        }
    }
#endif
