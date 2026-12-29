import Foundation

func agentText(_ key: String.LocalizationValue) -> String {
    String(localized: key, table: "Agents")
}
