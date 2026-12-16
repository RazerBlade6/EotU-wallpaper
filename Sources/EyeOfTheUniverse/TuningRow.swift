import AppKit
import EyeCore

/// One parameter in the tuning panel: its name, a slider over its range, a field with its value and
/// its unit.
///
/// The slider and the field both change the tuning through the store. The row shows what the
/// tuning holds only when it is refreshed, which the panel does after every change of the store.
///
/// While a switch the parameter needs is off the row is greyed: the slider and the field are
/// disabled and the name and the unit are in the disabled text colour. It still shows its value, and
/// its name is still bold while the value differs from the default's.
@MainActor
final class TuningRow: NSView {
    /// The width of the name, in points.
    static let nameWidth: CGFloat = 150
    /// The width of the value field, in points.
    static let valueWidth: CGFloat = 70
    /// The width of the unit, in points.
    static let unitWidth: CGFloat = 24

    let parameter: TuningParameter
    /// The parameter's label, bold while the value differs from the default's.
    let nameLabel: NSTextField
    let slider: NSSlider
    /// The value, which can be typed into.
    let valueField: NSTextField
    let unitLabel: NSTextField

    private let store: TuningStore

    /// Whether the value differs from the default's, the store's `defaultTuning`, which shows as a
    /// bold name.
    private(set) var isMarkedChanged = false

    /// Whether the row is greyed, since a switch the parameter needs is off.
    private(set) var isGreyed = false

    private static let fontSize = NSFont.systemFontSize(for: .small)

    init(parameter: TuningParameter, store: TuningStore) {
        self.parameter = parameter
        self.store = store
        nameLabel = NSTextField(labelWithString: parameter.label)
        slider = NSSlider(
            value: parameter.range.lowerBound,
            minValue: parameter.range.lowerBound,
            maxValue: parameter.range.upperBound,
            target: nil,
            action: nil
        )
        valueField = NSTextField(string: "")
        unitLabel = NSTextField(labelWithString: parameter.unit)
        super.init(frame: .zero)

        nameLabel.font = .systemFont(ofSize: Self.fontSize)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.toolTip = parameter.key

        slider.controlSize = .small
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(sliderMoved(_:))

        valueField.controlSize = .small
        valueField.font = .monospacedDigitSystemFont(ofSize: Self.fontSize, weight: .regular)
        valueField.alignment = .right
        valueField.isEditable = true
        valueField.isSelectable = true
        // The field commits on Return and when editing ends some other way, such as by Tab or a click
        // elsewhere.
        valueField.cell?.sendsActionOnEndEditing = true
        valueField.target = self
        valueField.action = #selector(valueCommitted(_:))

        unitLabel.font = .systemFont(ofSize: Self.fontSize)
        unitLabel.textColor = .secondaryLabelColor

        for view in [nameLabel, slider, valueField, unitLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            nameLabel.widthAnchor.constraint(equalToConstant: Self.nameWidth),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            slider.leadingAnchor.constraint(equalTo: nameLabel.trailingAnchor, constant: 6),
            slider.centerYAnchor.constraint(equalTo: centerYAnchor),

            valueField.leadingAnchor.constraint(equalTo: slider.trailingAnchor, constant: 6),
            valueField.widthAnchor.constraint(equalToConstant: Self.valueWidth),
            valueField.centerYAnchor.constraint(equalTo: centerYAnchor),

            unitLabel.leadingAnchor.constraint(equalTo: valueField.trailingAnchor, constant: 4),
            unitLabel.widthAnchor.constraint(equalToConstant: Self.unitWidth),
            unitLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            unitLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            heightAnchor.constraint(equalTo: valueField.heightAnchor, constant: 4),
        ])
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("TuningRow is built in code.")
    }

    /// Shows the value the tuning holds: on the slider, in the field, and as the weight of the name;
    /// and greys the row while the parameter is not live.
    func refresh() {
        let value = store.tuning[parameter]
        slider.doubleValue = value
        valueField.stringValue = Self.text(for: value, in: parameter.range)
        isMarkedChanged = value != store.defaultTuning[parameter]
        nameLabel.font = isMarkedChanged
            ? .boldSystemFont(ofSize: Self.fontSize)
            : .systemFont(ofSize: Self.fontSize)

        isGreyed = !store.tuning.isLive(parameter)
        slider.isEnabled = !isGreyed
        valueField.isEnabled = !isGreyed
        nameLabel.textColor = isGreyed ? .disabledControlTextColor : .labelColor
        unitLabel.textColor = isGreyed ? .disabledControlTextColor : .secondaryLabelColor
    }

    @objc func sliderMoved(_ sender: Any?) {
        store.set(parameter, to: slider.doubleValue)
        refresh()
    }

    /// A number typed into the field is given to the store, which holds it to the range; anything
    /// else changes nothing. Either way the field then shows the value the tuning holds.
    @objc func valueCommitted(_ sender: Any?) {
        let text = valueField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = Double(text) {
            store.set(parameter, to: value)
        }
        refresh()
    }

    /// How many decimals a value in `range` is shown with, by the range's span: the narrower the
    /// range, the more decimals.
    nonisolated static func decimals(for range: ClosedRange<Double>) -> Int {
        let span = range.upperBound - range.lowerBound
        if span >= 100 { return 1 }
        if span >= 10 { return 2 }
        if span >= 1 { return 3 }
        if span >= 0.1 { return 4 }
        return 5
    }

    /// `value` with `decimals(for: range)` decimals and a full stop as the decimal separator,
    /// whatever the locale.
    nonisolated static func text(for value: Double, in range: ClosedRange<Double>) -> String {
        // `String(format:)` without a locale is not localised, so the separator is always a full stop.
        String(format: "%.\(decimals(for: range))f", value)
    }
}
