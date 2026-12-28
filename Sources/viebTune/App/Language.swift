import Foundation

/// A text in the language of the system, for places that take a plain string. `Text("…")`, `Button("…")` and the like look it up by themselves.
/// The German texts are in Resources/de.lproj. scripts/texts.py says what's missing there.
func say(_ text: String.LocalizationValue) -> String { String(localized: text) }
