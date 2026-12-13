import Foundation

@main struct TeamsWindowTests {
    static func main() throws {
        func window(_ id: UInt32, _ bundle: String = "com.microsoft.teams2", width: Double = 1000, layer: Int = 0) -> TeamsWindowCandidate {
            .init(id: id, processID: 20, bundleID: bundle, title: "window", frame: CGRect(x: 0, y: 0, width: width, height: 700), layer: layer)
        }
        let meeting = window(1)
        let otherApp = window(2, "com.google.Chrome")
        let toolbar = window(3, width: 180)
        let floating = window(4, layer: 10)
        let candidates = TeamsWindowSelector.candidates([otherApp, toolbar, meeting, floating])
        guard candidates.map(\.id) == [1], TeamsWindowSelector.automaticChoice(candidates)?.id == 1 else { throw bridgeError("Teamsの単独ウィンドウを取得できない、または他アプリ・ツールバーを含めた") }
        let multiple = TeamsWindowSelector.candidates([meeting, window(5, "com.microsoft.teams")])
        guard multiple.count == 2, TeamsWindowSelector.automaticChoice(multiple) == nil else { throw bridgeError("複数のTeams窓を勝手に決めた") }
        guard TeamsWindowSelector.candidates([window(6, "com.microsoft.teams2.fake"), window(7, width: .infinity)]).isEmpty else { throw bridgeError("不正なアプリIDまたは寸法を許可") }
        guard TeamsWindowSelector.automaticChoice([]) == nil else { throw bridgeError("窓なしで対象を作った") }
        print("PASS: Teams窓の限定、単独窓の自動選択、複数窓の選択要求、他アプリ除外")
    }
}
