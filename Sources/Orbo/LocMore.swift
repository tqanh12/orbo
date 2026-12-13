import Foundation

extension Strings {
    /// Interface strings for the other content languages (en/vi/de live in the main tables).
    static let uiMore: [String: [String: String]] = [
        "fr": uiFr,
        "es": uiEs,
        "it": uiIt,
        "pt": uiPt,
        "nl": uiNl,
        "pl": uiPl,
        "tr": uiTr,
        "ru": uiRu,
        "ja": uiJa,
        "ko": uiKo,
        "zh": uiZh,
        "th": uiTh,
        "id": uiId,
        "ar": uiAr,
        "hi": uiHi
    ]
    /// Translations of strings written inline in the UI, keyed by their English text.
    static let trMore: [String: [String: String]] = [
        "fr": trFr,
        "es": trEs,
        "it": trIt,
        "pt": trPt,
        "nl": trNl,
        "pl": trPl,
        "tr": trTr,
        "ru": trRu,
        "ja": trJa,
        "ko": trKo,
        "zh": trZh,
        "th": trTh,
        "id": trId,
        "ar": trAr,
        "hi": trHi,
        "de": trDe
    ]
}
