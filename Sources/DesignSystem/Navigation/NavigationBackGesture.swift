import SwiftUI

// إعادة تفعيل التمرير للرجوع (Swipe Back) عند إخفاء زر الرجوع الافتراضي

// MARK: - UINavigation Controller

extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    open override func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        // السماح بالتمرير فقط إذا كان هناك أكثر من شاشة في مسار التنقل (حتى لا يعلق الشاشة الرئيسية)
        return viewControllers.count > 1
    }
}
