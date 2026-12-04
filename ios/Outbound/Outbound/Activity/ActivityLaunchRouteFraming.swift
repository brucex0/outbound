import CoreGraphics
import MapKit

/// Keep the route between the header and bottom overlays independently of
/// where native attribution is placed. Native bottom padding already reserves
/// part of that space; reserve the remaining obstruction geographically.
enum ActivityLaunchRouteFraming {
    static func rect(
        paddedRouteRect rect: MKMapRect,
        viewportSize: CGSize?,
        topInset: CGFloat,
        bottomInset: CGFloat,
        nativeBottomInset: CGFloat? = nil
    ) -> MKMapRect {
        let nativeBottomInset = nativeBottomInset ?? bottomInset
        guard let viewportSize,
              viewportSize.width.isFinite, viewportSize.height.isFinite,
              topInset.isFinite, bottomInset.isFinite, nativeBottomInset.isFinite,
              viewportSize.width > 0, topInset >= 0, bottomInset >= 0,
              nativeBottomInset >= 0, nativeBottomInset <= bottomInset,
              !rect.isNull, !rect.isEmpty,
              rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.width.isFinite, rect.height.isFinite else { return rect }

        let usableHeight = viewportSize.height - topInset - bottomInset
        guard usableHeight > 0 else { return rect }
        let mapPointsPerPoint = max(
            rect.width / Double(viewportSize.width),
            rect.height / Double(usableHeight)
        )
        let headerHeight = Double(topInset) * mapPointsPerPoint
        let footerHeight = Double(bottomInset - nativeBottomInset) * mapPointsPerPoint
        guard headerHeight.isFinite, footerHeight.isFinite,
              (rect.minY - headerHeight).isFinite,
              (rect.height + headerHeight + footerHeight).isFinite else { return rect }

        // Map-point Y increases southward. Expand north and south at the
        // width/height-constrained fit scale so the route remains centered in
        // the unobstructed area, even when attribution stays below the cards.
        return MKMapRect(
            x: rect.minX,
            y: rect.minY - headerHeight,
            width: rect.width,
            height: rect.height + headerHeight + footerHeight
        )
    }
}
