import SwiftUI

#if !os(tvOS)
/// The brand Switch (lune-brand v3, `switch` / `switch-off`), matching the web client's Switch.
///
/// On: an accent track (`inkStrong`: Pure White on dark, Daylight Ink on light) with an
/// `onInkStrong` knob. Off: a `tone` 20% track with a white knob. The stock switch always draws a
/// white knob, which vanishes on the white on-track, so the app's settings use this instead.
/// The knob slides with the brand's `ui` curve, and Reduce Motion drops the slide.
public struct LuneSwitchToggleStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    private static let trackSize = CGSize(width: 51, height: 31)
    private static let knobInset: CGFloat = 2

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        let knob = Self.trackSize.height - Self.knobInset * 2
        let travel = Self.trackSize.width - Self.trackSize.height

        return HStack {
            configuration.label
            Spacer(minLength: 12)
            Capsule()
                .fill(configuration.isOn ? LuneColor.inkStrong : LuneColor.tone.opacity(0.2))
                .frame(width: Self.trackSize.width, height: Self.trackSize.height)
                .overlay(alignment: .leading) {
                    Circle()
                        .fill(configuration.isOn ? LuneColor.onInkStrong : Color.white)
                        .frame(width: knob, height: knob)
                        .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
                        .offset(x: Self.knobInset + (configuration.isOn ? travel : 0))
                }
                .animation(reduceMotion ? nil : LuneMotion.ui, value: configuration.isOn)
                .opacity(isEnabled ? 1 : 0.45)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard isEnabled else { return }
            configuration.isOn.toggle()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? Text("On") : Text("Off"))
        .accessibilityAction {
            guard isEnabled else { return }
            configuration.isOn.toggle()
        }
    }
}

extension ToggleStyle where Self == LuneSwitchToggleStyle {
    /// The brand Switch: accent track with a contrasting knob. See ``LuneSwitchToggleStyle``.
    public static var luneSwitch: LuneSwitchToggleStyle { LuneSwitchToggleStyle() }
}
#endif
