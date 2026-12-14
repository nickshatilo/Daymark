import Foundation

/// Only used with the isolated --demo launch argument. No device calendars are accessed.
enum Samples {
    static func events(on date: Date) -> [Entry] {
        let c = Calendar.planner
        var items = [Entry]()
        func add(
            _ offset: Int, _ hour: Int, _ title: String, _ source: String, _ minutes: Int = 60, _ place: String = ""
        ) {
            let start = c.at(hour, on: c.add(offset, to: date))
            items.append(
                Entry(
                    calendar: source, title: title, start: start,
                    end: c.add(minutes, .minute, to: start), allDay: hour == 0,
                    location: place, task: source == "tasks"))
        }
        for i in -5...5 {
            add(7 * i, 9, "Team standup", "work", 30, "Studio 2")
            add(7 * i + 2, 8, "Morning run", "personal", 45)
            add(7 * i + 3, 14, "Design review", "work", 90)
            add(7 * i + 5, 10, "Farmers’ market", "home")
        }
        add(-9, 0, "Coast weekend", "home", 2880)
        add(-6, 12, "Lunch with Mia", "personal")
        add(-4, 17, "Pottery class", "personal")
        add(-2, 19, "Film night", "home")
        add(0, 12, "Lunch with Sam", "personal", 60, "Café Lisboa")
        add(0, 16, "Pick up prints", "tasks", 30)
        add(1, 10, "Planning session", "work", 120, "North office")
        add(1, 11, "Client call", "personal", 45)
        add(1, 18, "Dinner with Ana", "home", 90, "Prado")
        add(2, 16, "Book train tickets", "tasks")
        add(4, 0, "Maya’s birthday", "home", 1440)
        add(6, 11, "Brunch", "personal")
        add(8, 15, "Dentist", "personal")
        add(10, 0, "Winter break", "personal", 4320)
        add(15, 17, "Gallery opening", "home")
        return items
    }
}
