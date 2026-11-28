import AppIntents
import PennyData
import PennyUI
import SwiftUI

@main
struct PennyApp: App {
    private let configuration: Result<AppConfiguration, AppConfiguration.Invalid>
    private let services: AppServices
    /// The ledger store, sign-in and Shortcuts store, made before any scene: an App Intent can
    /// launch Penny in the background with no window (MAZ-291).
    private let runtime: PennyRuntime?
    /// APNs and notification callbacks (MAZ-79, PennyUI.PushNotifications).
    @UIApplicationDelegateAdaptor(PennyAppDelegate.self) private var appDelegate
    #if PENNY_TEST_CONTROLS
        private let controls = TestControls.fromProcess()
    #endif

    init() {
        let configuration = Result { () throws(AppConfiguration.Invalid) in try AppConfiguration.fromMainBundle() }
        #if PENNY_TEST_CONTROLS
            if case .success(let loaded) = configuration {
                do {
                    try controls.prepareStorage(appGroup: loaded.appGroup)
                } catch {
                    preconditionFailure("Test controls could not prepare storage: \(error)")
                }
            }
            self.configuration = configuration.map(controls.apply)
            services = controls.apply(AppServices.live())
        #else
            self.configuration = configuration
            services = AppServices.live()
        #endif
        if case .success(let loaded) = self.configuration {
            let runtime = PennyRuntime(
                configuration: loaded, services: services, notifications: PennyAppDelegate.sharedNotifications)
            self.runtime = runtime
            AppDependencyManager.shared.add(dependency: runtime)
        } else {
            runtime = nil
        }
    }

    var body: some Scene {
        WindowGroup {
            #if PENNY_TEST_CONTROLS
                RootView(
                    configuration: configuration, services: services, notifications: appDelegate.notifications,
                    runtime: runtime
                )
                .modifier(TestAccessibilityOverrides(controls: controls))
                .modifier(TestNotificationInjection(controls: controls, notifications: appDelegate.notifications))
                .modifier(TestCaptures(controls: controls, runtime: runtime))
            #else
                RootView(
                    configuration: configuration, services: services, notifications: appDelegate.notifications,
                    runtime: runtime)
            #endif
        }
    }
}
