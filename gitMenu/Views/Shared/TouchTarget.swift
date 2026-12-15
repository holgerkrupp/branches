import SwiftUI

extension View {
    /// Gives small icon-only controls a comfortable hit area on touch devices
    /// (44 pt minimum on iPhone/iPad) while keeping native density on the Mac.
    func touchTarget() -> some View {
        #if os(iOS)
        self.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        #else
        self
        #endif
    }
}
