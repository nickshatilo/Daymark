import SwiftUI

struct WeatherCity: Codable, Equatable, Identifiable {
    let id: Int
    let name: String
    let country: String?
    let admin1: String?
    let latitude: Double
    let longitude: Double
    var label: String { [name, admin1 == name ? nil : admin1, country].compactMap { $0 }.joined(separator: ", ") }
}

struct Forecast: Equatable {
    let code: Int
    let high: Double
    let low: Double
    var symbol: String {
        switch code {
        case 0, 1: "sun.max.fill"
        case 2: "cloud.sun.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "cloud.rain.fill"
        }
    }

    private struct Places: Decodable { let results: [WeatherCity]? }
    private struct Response: Decodable {
        struct Daily: Decodable {
            let time: [String]
            let weather_code: [Int]
            let temperature_2m_max: [Double]
            let temperature_2m_min: [Double]
        }
        let daily: Daily
    }
    static func find(_ city: String) async throws -> [WeatherCity] {
        let url = URL(string: "https://geocoding-api.open-meteo.com/v1/search")!.appending(queryItems: [
            URLQueryItem(name: "name", value: city), URLQueryItem(name: "count", value: "5"),
        ])
        let (data, _) = try await URLSession.shared.data(from: url)
        return try JSONDecoder().decode(Places.self, from: data).results ?? []
    }
    static func load(_ city: WeatherCity) async throws -> [Date: Forecast] {
        let url = URL(string: "https://api.open-meteo.com/v1/forecast")!.appending(queryItems: [
            URLQueryItem(name: "latitude", value: String(city.latitude)),
            URLQueryItem(name: "longitude", value: String(city.longitude)),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "14"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
        ])
        let (data, _) = try await URLSession.shared.data(from: url)
        let daily = try JSONDecoder().decode(Response.self, from: data).daily
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        var days = [Date: Forecast]()
        let count = min(
            daily.time.count, daily.weather_code.count, daily.temperature_2m_max.count, daily.temperature_2m_min.count
        )
        for i in 0..<count {
            if let date = formatter.date(from: daily.time[i]) {
                days[date] = Forecast(
                    code: daily.weather_code[i], high: daily.temperature_2m_max[i], low: daily.temperature_2m_min[i])
            }
        }
        return days
    }
}

struct WeatherSettings: View {
    @Environment(Planner.self) private var plan
    @State private var city = ""
    @State private var results = [WeatherCity]()
    @State private var error: String?
    @State private var loading = false
    var body: some View {
        Section {
            if let city = plan.library.city {
                Text(city.label)
                Toggle(
                    "Fahrenheit",
                    isOn: Binding(
                        get: { plan.library.fahrenheit ?? false },
                        set: { value in
                            plan.change { $0.fahrenheit = value }
                        }))
                if let error = plan.weatherIssue { Text(error) }
                Button("Turn Off Weather") {
                    plan.change { $0.city = nil }
                    plan.forecast = [:]
                }
            } else {
                HStack {
                    TextField("City", text: $city)
                    Button("Find") {
                        loading = true
                        error = nil
                        Task {
                            defer { loading = false }
                            do {
                                results = try await Forecast.find(city)
                                if results.isEmpty { error = "No matching cities." }
                            } catch { self.error = error.localizedDescription }
                        }
                    }.disabled(city.count < 2 || loading)
                }
                ForEach(results) { match in
                    Button(match.label) {
                        plan.change { $0.city = match }
                        Task { await plan.loadWeather(force: true) }
                    }
                }
                if let error { Text(error) }
            }
        } header: {
            Text("Weather")
        } footer: {
            Text(
                "City searches and the chosen city’s coordinates go to [Open-Meteo](https://open-meteo.com/). No events or device location are sent."
            )
        }
    }
}

struct ForecastLabel: View {
    @Environment(Planner.self) private var plan
    let day: Date
    var iconOnly = false
    func temp(_ n: Double) -> String { "\(Int((plan.library.fahrenheit == true ? n*1.8 + 32 : n).rounded()))°" }
    var body: some View {
        if let f = plan.forecast[day] {
            HStack(spacing: 3) {
                Image(systemName: f.symbol).symbolRenderingMode(.multicolor)
                if !iconOnly { Text("\(temp(f.high))/\(temp(f.low))").font(.caption2.weight(.medium)).fixedSize() }
            }.help("Weather by Open-Meteo")
        }
    }
}
