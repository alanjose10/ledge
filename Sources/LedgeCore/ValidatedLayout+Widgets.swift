import Foundation

extension ValidatedLayout {
    /// The widgets of one type on all pages, in page and layout order. A widget with a `problem` is included: the
    /// caller decides whether to skip it.
    public func widgets(ofType type: String) -> [PlacedWidget] {
        pages.flatMap(\.widgets).filter { $0.spec.type == type }
    }
}
