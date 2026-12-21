import AlenaCore
import SwiftUI

enum AlenaTheme {
  static let canvas = Color(red: 17 / 255, green: 14 / 255, blue: 12 / 255)
  static let card = Color(red: 28 / 255, green: 22 / 255, blue: 19 / 255)
  static let orange = Color(red: 232 / 255, green: 117 / 255, blue: 42 / 255)
  static let green = Color.mint
  static let amber = Color.yellow
  static let red = Color.pink
}
extension View {
  func copper() -> some View {
    padding(12).frame(maxWidth: .infinity, alignment: .leading)
      .background(AlenaTheme.card, in: RoundedRectangle(cornerRadius: 16))
      .overlay(
        RoundedRectangle(cornerRadius: 16).stroke(AlenaTheme.orange.opacity(0.27), lineWidth: 0.7))
  }
  func badge(_ color: Color = AlenaTheme.orange) -> some View {
    font(.caption.monospacedDigit().weight(.medium)).foregroundStyle(color).padding(.horizontal, 8)
      .padding(.vertical, 4).background(color.opacity(0.13), in: Capsule())
  }
  func groupID(_ id: String) -> some View {
    accessibilityElement(children: .contain).accessibilityIdentifier("alena." + id)
  }
}
extension AlenaComputeNode {
  var shortName: String {
    switch kind {
    case .macStudio: return "Studio"
    case .macBookPro: return "M5 Pro"
    case .rdmaCluster: return "TB5 RDMA"
    case .pcGpu: return "ROGSTER 4070S"
    case .hub: return "M1 Hub"
    case .ipad: return "iPad"
    case .iphoneDuo: return "Duo"
    }
  }
}
