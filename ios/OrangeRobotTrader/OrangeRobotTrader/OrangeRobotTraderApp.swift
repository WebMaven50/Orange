import UIKit
import SwiftUI
import OrangeRobotKit

@main
struct OrangeRobotTraderApp: App {
    @State private var model = GameModel()
    @UIApplicationDelegateAdaptor(PushAppDelegate.self) private var pushDelegate

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @Bindable var model: GameModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch model.phase {
            case .intro: IntroView(model: model)
            case .playing: TradingView(model: model)
            case .ended: EndView(model: model)
            }
            if let q = model.quote {
                QuoteCardView(quote: q) { model.dismissQuote() }
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .onAppear { Activity.track(.appOpen) }
        .onChange(of: model.anySheetOpen) { _, open in
            if open { model.autoPause() } else { model.autoResume() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { model.pauseForBackground() }
            // Pick up any days of price history that finished since the app last looked.
            else { Task { await HistorySync.refresh() } }
        }
        .task { await HistorySync.refresh() }
        .sheet(isPresented: $model.showStartPicker) {
            StartPickerView { choice in model.startNewRun(choice) }
                .presentationDetents([.large])
        }
        .sheet(isPresented: $model.showInfo) { InfoView() }
        .overlay {
            if model.showNotifyPrompt {
                NotifyPromptView { yes in
                    model.showNotifyPrompt = false
                    Task { await GameNotifications.answerPrompt(yes: yes) }
                }
                .transition(.opacity)
            }
        }
        .sheet(isPresented: $model.showLeaderboard) { LeaderboardSheet() }
        .sheet(isPresented: $model.showPrologue) { PrologueView() }
        .sheet(isPresented: $model.showNews) { NewsView(model: model).presentationDetents([.large]) }
        .sheet(isPresented: $model.showPositions) {
            PositionsView(model: model).presentationDetents([.large])
        }
    }
}
