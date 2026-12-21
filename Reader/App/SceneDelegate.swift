import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {

    var window: UIWindow?

    func scene(_ scene: UIScene,
               willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.backgroundColor = Palette.paper
        // 页面自带四套配色（纸 / 黑 / 绿 / 羊皮卷），别让系统深色模式插手
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = ReaderViewController()
        self.window = window
        window.makeKeyAndVisible()
    }
}
