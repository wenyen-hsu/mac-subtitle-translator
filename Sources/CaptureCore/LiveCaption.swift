/// A translation may finish after recognition has extended or corrected the phrase.
@MainActor
public final class LiveCaption {
    public private(set) var original = ""
    public private(set) var translation = ""
    private var translatedPrefix = ""

    public init() {}

    public func recognize(_ text: String) {
        original = text
        if !text.hasPrefix(translatedPrefix) {
            translatedPrefix = ""
            translation = ""
        }
    }

    public func accept(_ result: String, for prefix: String) -> Bool {
        guard original.hasPrefix(prefix) else { return false }
        translatedPrefix = prefix
        translation = result
        return true
    }
}
