import UIKit
import SwiftUI
import PiksCore

@objc(ShareViewController)
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(
            rootView: VStack(spacing: 12) {
                Text("Share to Piks")
                    .font(.headline)
                Button("Close") { [weak self] in
                    self?.extensionContext?.completeRequest(returningItems: nil)
                }
            }
            .padding()
        )
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}
