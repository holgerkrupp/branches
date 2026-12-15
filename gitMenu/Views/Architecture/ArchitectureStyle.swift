#if os(macOS)
import SwiftUI

extension ArchitectureComponentKind {
    var symbolName: String {
        switch self {
        case .app: return "app"
        case .ui: return "macwindow"
        case .state: return "slider.horizontal.3"
        case .service: return "gearshape.2"
        case .domain: return "square.stack.3d.up"
        case .infrastructure: return "externaldrive"
        case .module: return "shippingbox"
        case .file: return "doc"
        case .group: return "folder"
        case .test: return "checkmark.seal"
        case .unknown: return "square.dashed"
        }
    }

    var tint: Color {
        switch self {
        case .app: return .pink
        case .ui: return .blue
        case .state: return .purple
        case .service: return .orange
        case .domain: return .green
        case .infrastructure: return .brown
        case .test: return .mint
        case .module: return .indigo
        case .file, .group, .unknown: return .gray
        }
    }

    var title: String {
        switch self {
        case .ui: return "UI"
        case .domain: return "Model"
        case .unknown: return "Component"
        default: return rawValue.capitalized
        }
    }
}
#endif
