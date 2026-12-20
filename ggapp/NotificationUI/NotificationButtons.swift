// Exact macOS 27.3 NotificationButtonStyle.makeBody(configuration:) implementation for GGNotificationUI.dylib.
// Verified against macOS 27.3 (26C5047e) NotificationCenter.app (0x10006c20c..0x10006c950).
import SwiftUI

@_silgen_name("gg_notif_cgfloat_metadata")
public func ggNotifCGFloatMetadata() -> UnsafeRawPointer {
    unsafeBitCast(CGFloat.self as Any.Type, to: UnsafeRawPointer.self)
}

@_silgen_name("gg_notif_opt_cgfloat_metadata")
public func ggNotifOptCGFloatMetadata() -> UnsafeRawPointer {
    unsafeBitCast(Optional<CGFloat>.self as Any.Type, to: UnsafeRawPointer.self)
}

/// Reads the runtime-validated 40-byte NotificationCenterApp.NotificationButtonStyle struct:
///   +0:  height: CGFloat
///   +8:  width payload: CGFloat
///   +16: width optional tag (0 = .some, 1 = .none)
///   +24: cornerRadius: CGFloat
///   +32: padding: CGFloat
/// Called from _gg_notif_button_make_body_thunk in NotificationButtons.m.
@_silgen_name("gg_notif_button_make_body")
public func ggNotifButtonMakeBody(
    _ configuration: ButtonStyleConfiguration,
    _ stylePtr: UnsafeRawPointer
) -> AnyView {
    let height = stylePtr.load(fromByteOffset: 0, as: CGFloat.self)
    let widthTag = stylePtr.load(fromByteOffset: 16, as: UInt8.self)
    let width: CGFloat? = (widthTag == 0) ? stylePtr.load(fromByteOffset: 8, as: CGFloat.self) : nil
    let cornerRadius = stylePtr.load(fromByteOffset: 24, as: CGFloat.self)
    let padding = stylePtr.load(fromByteOffset: 32, as: CGFloat.self)
    let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    let pressOverlay = configuration.isPressed ? AnyShapeStyle(.quaternary) : AnyShapeStyle(Color.clear)
    return AnyView(
        configuration.label
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, padding)
            .frame(width: width, height: height, alignment: .center)
            .clipped()
            .contentShape(shape.inset(by: -4.0))
            .overlay(pressOverlay, in: shape)
            ._glassEffect(.regular, in: shape)
            ._glassEffectZIndex(1.0)
            .glassEffectTransition(.identity)
    )
}
