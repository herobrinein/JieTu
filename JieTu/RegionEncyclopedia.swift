import SwiftUI
import WebKit

enum EncyclopediaSource: String, CaseIterable {
    case baidu, wikipedia

    var title: String {
        switch self {
        case .baidu: "百度百科"
        case .wikipedia: "维基百科"
        }
    }

    // Both providers have separate articles for each of the four regions named 鼓楼区.
    private static let gulouBaiduIDs = [
        "320106": "15301", "320302": "10574900", "350102": "10574917", "410204": "10574910"
    ]

    private static let wikipediaTitles = [
        "350527": "金门县_(中华人民共和国)",
        "710000": "台湾省_(中华人民共和国)"
    ]

    func url(for region: AdministrativeRegion, qualifyName: Bool) -> URL? {
        let parents = region.parents.components(separatedBy: " · ").filter { !$0.isEmpty }
        let terms = qualifyName ? Array(parents.suffix(region.level.usesLocalBoundaries ? 1 : parents.count)) + [region.name] : [region.name]

        var components = URLComponents()
        components.scheme = "https"
        switch self {
        case .baidu:
            components.host = "wapbaike.baidu.com"
            if let id = Self.gulouBaiduIDs[region.id] {
                components.path = "/item/\(region.name)/\(id)"
            } else {
                components.path = "/search/word"
                components.queryItems = [URLQueryItem(name: "word", value: terms.joined(separator: " "))]
            }
        case .wikipedia:
            components.host = "zh.wikipedia.org"
            if let title = Self.wikipediaTitles[region.id] {
                components.path = "/wiki/" + title
            } else if Self.gulouBaiduIDs[region.id] != nil, let city = parents.last {
                components.path = "/wiki/\(region.name)_(\(city))"
            } else {
                components.path = "/w/index.php"
                components.queryItems = [
                    URLQueryItem(name: "title", value: "Special:Search"),
                    URLQueryItem(name: "search", value: terms.joined(separator: " "))
                ]
            }
        }
        return components.url
    }
}

struct RegionEncyclopedia: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page: WebPage
    @State private var initialURL: URL?
    @State private var loadAttempt = 0
    @State private var loadFailed = false

    let region: AdministrativeRegion
    let source: EncyclopediaSource

    init(region: AdministrativeRegion, source: EncyclopediaSource) {
        self.region = region
        self.source = source
        var configuration = WebPage.Configuration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultNavigationPreferences.preferredContentMode = .mobile
        _page = State(initialValue: WebPage(configuration: configuration, navigationDecider: WebNavigation()))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                WebView(page)
                    .environment(\.openURL, OpenURLAction { _ in .discarded })
                if loadFailed {
                    ContentUnavailableView {
                        Label("百科暂时无法加载", systemImage: "book.closed")
                    } description: {
                        Text(region.name)
                    } actions: {
                        Button("重试") { loadAttempt += 1 }
                            .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.background)
                } else if page.url == nil {
                    ProgressView("正在打开词条…")
                }
            }
            .navigationTitle(source.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark", role: .cancel) { dismiss() }
                        .accessibilityIdentifier("dismiss-region-encyclopedia")
                }
                ToolbarItem(placement: .primaryAction) {
                    if let url = page.url ?? initialURL {
                        Link(destination: url) {
                            Label("在浏览器中打开", systemImage: "safari")
                        }
                        .accessibilityIdentifier("region-encyclopedia-browser")
                    }
                }
            }
        }
        .task(id: loadAttempt, load)
    }

    private func load() async {
        loadFailed = false
        if initialURL == nil {
            let ambiguous = (try? await BoundaryDatabase.shared.hasNamesake(of: region)) ?? true
            guard !Task.isCancelled else { return }
            initialURL = source.url(for: region, qualifyName: ambiguous || region.level == .township
                                    || region.level == .taiwanTownship)
        }
        guard let initialURL else {
            loadFailed = true
            return
        }
        do {
            for try await _ in page.load(URLRequest(url: initialURL, timeoutInterval: 25)) {}
        } catch {
            if !Task.isCancelled { loadFailed = true }
        }
    }

    private struct WebNavigation: WebPage.NavigationDeciding {
        func decidePolicy(for action: WebPage.NavigationAction,
                          preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy {
            action.request.url?.scheme == "https" ? .allow : .cancel
        }
    }
}
