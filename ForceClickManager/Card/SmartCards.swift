import AppKit
import SwiftUI
import WebKit
import MapKit

/// Кнопка умной карточки: действие выполняет координатор.
struct SmartButton: Identifiable {
    let id = UUID()
    let title: String
    let systemImage: String
    let action: () -> Void
}

/// Карточки по типу текста: ссылка, адрес, сумма, единицы, дата, телефон, почта.
enum SmartCard {
    case link(LinkPreviewModel)
    case map(MapLookupModel)
    case info(InfoCardModel)

    var width: CGFloat {
        switch self {
        case .link: return 560
        case .map: return 420
        case .info: return 360
        }
    }
}

// MARK: - Ссылка: мини-браузер

@MainActor
final class LinkPreviewModel: NSObject, ObservableObject, WKNavigationDelegate {
    let url: URL
    let webView: WKWebView
    var buttons: [SmartButton] = []

    @Published var pageTitle = ""
    @Published var loading = true
    @Published var progress: Double = 0.05
    @Published var loadError: String?
    @Published var summary: String?
    @Published var summarizing = false

    private var progressObservation: NSKeyValueObservation?

    init(url: URL) {
        self.url = url
        let config = WKWebViewConfiguration()
        // Без cookies и истории: предпросмотр не оставляет следов и не входит в аккаунты.
        config.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 532, height: 360), configuration: config)
        super.init()
        webView.navigationDelegate = self
        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
            let p = wv.estimatedProgress
            DispatchQueue.main.async { self?.progress = p }
        }
        webView.load(URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 20))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        pageTitle = webView.title ?? ""
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loading = false
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loading = false
        loadError = LF("Страница не загрузилась: %@", error.localizedDescription)
    }

    /// Текст страницы для краткого пересказа — не больше 6000 символов.
    func pageText(_ completion: @escaping (String?) -> Void) {
        webView.evaluateJavaScript("document.body ? document.body.innerText.slice(0, 6000) : ''") { result, _ in
            completion(result as? String)
        }
    }

    func stop() {
        webView.stopLoading()
        progressObservation = nil
    }
}

struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

@MainActor
struct LinkCardView: View {
    @ObservedObject var model: LinkPreviewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.pageTitle.isEmpty {
                Text(model.pageTitle).font(.system(size: 13, weight: .medium)).lineLimit(2)
            }
            ZStack(alignment: .top) {
                WebViewHost(webView: model.webView)
                    .frame(height: 360)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
                if model.loading {
                    ProgressView(value: model.progress).progressViewStyle(.linear).padding(.horizontal, 6)
                }
            }
            if let e = model.loadError {
                Label(e, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            if model.summarizing {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text(L("Пересказываю страницу…")).foregroundStyle(.secondary) }
            } else if let s = model.summary {
                Text(s).font(.system(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            SmartButtonsRow(buttons: model.buttons)
        }
    }
}

// MARK: - Адрес: карта и организации рядом

@MainActor
final class MapLookupModel: ObservableObject {
    let query: String
    var buttons: [SmartButton] = []

    @Published var coordinate: CLLocationCoordinate2D?
    @Published var placeTitle: String?
    @Published var places: [String] = []
    @Published var status: String? = L("Ищу на карте…")

    init(query: String) {
        self.query = query
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        MKLocalSearch(request: request).start { [weak self] response, _ in
            DispatchQueue.main.async { self?.found(response?.mapItems.first) }
        }
    }

    private func found(_ item: MKMapItem?) {
        guard let item else { status = L("Не удалось найти этот адрес на карте."); return }
        let coord = item.placemark.coordinate
        coordinate = coord
        placeTitle = item.placemark.title
        status = nil
        let poi = MKLocalPointsOfInterestRequest(center: coord, radius: 150)
        MKLocalSearch(request: poi).start { [weak self] response, _ in
            let names = (response?.mapItems ?? []).compactMap(\.name)
            DispatchQueue.main.async { self?.places = Array(NSOrderedSet(array: names).array.compactMap { $0 as? String }.prefix(5)) }
        }
    }
}

struct MapSnippet: NSViewRepresentable {
    let coordinate: CLLocationCoordinate2D?

    func makeNSView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.showsCompass = false
        map.showsZoomControls = true
        return map
    }

    func updateNSView(_ map: MKMapView, context: Context) {
        guard let c = coordinate else { return }
        if map.annotations.isEmpty {
            let pin = MKPointAnnotation()
            pin.coordinate = c
            map.addAnnotation(pin)
            map.setRegion(MKCoordinateRegion(center: c, latitudinalMeters: 600, longitudinalMeters: 600), animated: false)
        }
    }
}

@MainActor
struct MapCardView: View {
    @ObservedObject var model: MapLookupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                MapSnippet(coordinate: model.coordinate)
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                if let s = model.status {
                    Text(s).font(.callout).padding(8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                }
            }
            if let t = model.placeTitle {
                Text(t).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !model.places.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Рядом:")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(model.places, id: \.self) { Text("• \($0)").font(.system(size: 12)) }
                }
            }
            SmartButtonsRow(buttons: model.buttons)
        }
    }
}

// MARK: - Пересчёт: деньги, единицы, дата, телефон, почта

@MainActor
final class InfoCardModel: ObservableObject {
    let icon: String
    @Published var lines: [String]
    @Published var note: String?
    var buttons: [SmartButton] = []

    init(icon: String, lines: [String], note: String? = nil) {
        self.icon = icon
        self.lines = lines
        self.note = note
    }
}

@MainActor
struct InfoCardView: View {
    @ObservedObject var model: InfoCardModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: model.icon).font(.system(size: 20)).foregroundStyle(.tint).frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(model.lines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 15, weight: .medium)).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let n = model.note {
                        Text(n).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            SmartButtonsRow(buttons: model.buttons)
        }
    }
}

@MainActor
struct SmartButtonsRow: View {
    let buttons: [SmartButton]

    var body: some View {
        if !buttons.isEmpty {
            HStack(spacing: 6) {
                ForEach(buttons) { b in
                    Button { b.action() } label: { Label(b.title, systemImage: b.systemImage) }
                }
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
        }
    }
}

@MainActor
struct SmartCardView: View {
    let card: SmartCard

    var body: some View {
        switch card {
        case .link(let m): LinkCardView(model: m)
        case .map(let m): MapCardView(model: m)
        case .info(let m): InfoCardView(model: m)
        }
    }
}

// MARK: - Курсы валют (кэш на день)

/// Источник курсов: для России и соседей — ЦБ РФ, для остального мира — ExchangeRate-API (бесплатно, без ключа).
/// Если основной источник недоступен — пробуем второй. Отправляется только запрос курса, ваш текст — нет.
@MainActor
enum CurrencyService {
    struct Result {
        let rates: [String: Double]
        let date: String
        let source: String
    }

    private static var cache: (day: String, result: Result)?

    static var prefersCBR: Bool {
        Loc.code == "ru" || ["RUB", "BYN", "KZT", "UAH"].contains(CurrencyRates.homeCurrency)
    }

    static func rates() async throws -> Result {
        let today = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        if let c = cache, c.day == today { return c.result }
        let order: [() async throws -> Result] = prefersCBR ? [cbr, openER] : [openER, cbr]
        var lastError: Error = AnswerError.empty
        for load in order {
            do {
                let r = try await load()
                cache = (today, r)
                return r
            } catch { lastError = error }
        }
        throw lastError
    }

    private static func fetch(_ url: String) async throws -> Data {
        var req = URLRequest(url: URL(string: url)!)
        req.timeoutInterval = 8
        return try await HTTP.session(timeout: 8).data(for: req).0
    }

    private static func cbr() async throws -> Result {
        guard let p = CurrencyRates.parse(try await fetch("https://www.cbr-xml-daily.ru/daily_json.js")) else { throw AnswerError.empty }
        return Result(rates: p.rates, date: p.date, source: L("ЦБ РФ"))
    }

    private static func openER() async throws -> Result {
        guard let p = CurrencyRates.parseOpenER(try await fetch("https://open.er-api.com/v6/latest/USD")) else { throw AnswerError.empty }
        return Result(rates: p.rates, date: p.date, source: "ExchangeRate-API")
    }
}
