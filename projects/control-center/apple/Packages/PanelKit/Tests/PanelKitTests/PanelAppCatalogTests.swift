import Testing

@testable import PanelKit

@Suite struct PanelAppCatalogTests {
    @Test func keepsFeatureRoutesWithoutSettings() {
        let apps = PanelAppCatalog.standard.apps
        #expect(Array(apps.prefix(5).map(\.id)) == ["calendar", "weather", "lights", "climate", "car"])
        #expect(Array(apps.dropFirst(5).prefix(3).map(\.id)) == ["wifi", "music", "timer"])
        #expect(PanelAppCatalog.standard.app(id: "settings") == nil)
        #expect(PanelAppCatalog.standard.app(id: "cameras") == nil)
        #expect(PanelAppCatalog.standard.app(id: "clock") == nil)
        #expect(PanelAppCatalog.standard.app(id: "photos") == nil)
        #expect(apps.first { $0.id == "booth" }?.route == .photoBooth)
    }
    @Test func everyFeatureHasExactlyOneApp() {
        let routes = PanelAppCatalog.standard.apps.compactMap { app -> PanelAppFeature? in
            if case .feature(let feature) = app.route { return feature }
            return nil
        }
        #expect(Set(routes) == Set(PanelAppFeature.allCases))
        #expect(routes.count == PanelAppFeature.allCases.count)
    }
    @Test func rejectsDuplicateIdentity() throws {
        let app = try #require(PanelAppCatalog.standard.apps.first)
        #expect(throws: PanelAppCatalog.ValidationError.duplicateID(app.id)) {
            try PanelAppCatalog(apps: [app, app])
        }
    }
    @Test func rejectsMissingMetadata() {
        #expect(throws: PanelAppCatalog.ValidationError.emptyMetadata) {
            try PanelAppCatalog(apps: [
                .init(id: "empty", name: "", symbol: "gear", accent: "#ffffff", route: .timer)
            ])
        }
    }
    @Test func navigationAlwaysReturnsToDashboard() {
        var state = PanelShellState()
        #expect(state.screen == .dashboard)
        for id in ["settings", "clock", "launcher", "missing"] {
            let opened = state.open(id)
            #expect(!opened)
            #expect(state.screen == .dashboard)
        }
        for app in PanelAppCatalog.standard.apps {
            let opened = state.open(app.id)
            #expect(opened)
            #expect(state.screen == .app(app.id))
            let wrong = state.appDestinationDisappeared("missing")
            #expect(!wrong)
            #expect(state.screen == .app(app.id))
            let recovered = state.appDestinationDisappeared(app.id)
            #expect(recovered)
            #expect(state.screen == .dashboard)
            state.open(app.id)
            state.showDashboard()
            let alreadyClosed = state.appDestinationDisappeared(app.id)
            #expect(!alreadyClosed)
            #expect(state.screen == .dashboard)
        }
    }
}
