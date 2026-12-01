import SwiftUI
#if os(iOS)
import UIKit

/// iPhone/iPad: metin alanının dışında herhangi bir yere dokununca klavye
/// kapanır. Pencereye tek bir dokunma algılayıcı eklenir; dokunuşu
/// engellemez (düğmeler çalışmaya devam eder) ve metin alanlarına yapılan
/// dokunuşları yok sayar.
private final class KeyboardDismissInstallerView: UIView, UIGestureRecognizerDelegate {
    private weak var installedWindow: UIWindow?
    private var recognizer: UITapGestureRecognizer?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard let window, window !== installedWindow else { return }
        if let recognizer, let old = installedWindow { old.removeGestureRecognizer(recognizer) }
        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
        recognizer = tap
        installedWindow = window
    }

    @objc private func dismissKeyboard() {
        installedWindow?.endEditing(true)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var view = touch.view
        while let current = view {
            if current is UITextField || current is UITextView || current is UISearchBar { return false }
            view = current.superview
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

private struct KeyboardDismissInstaller: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = KeyboardDismissInstallerView()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}
#endif

extension View {
    /// Metin alanı dışına dokununca klavyeyi kapatır (yalnızca iOS/iPadOS).
    func dismissesKeyboardOnTapOutside() -> some View {
        #if os(iOS)
        background(KeyboardDismissInstaller().frame(width: 0, height: 0))
        #else
        self
        #endif
    }
}
