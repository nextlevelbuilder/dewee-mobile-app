import DeweeCore
import Foundation

func dataText(_ key: String.LocalizationValue) -> String {
    String(localized: key, table: "Integrations")
}
