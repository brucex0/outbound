import CoreGraphics
import MapKit

/// MapKit fits the launch rectangle above its native bottom attribution inset.
/// Reserve the header geographically as well, so top safe-area propagation
/// cannot put the selected route behind Today's header or Dynamic Island.
enum ActivityLaunchRouteFraming {
    static func rect(
        paddedRouteRect rect: MKMapRect,
        viewportSize: CGSize?,
        topInset: CGFloat,
        bottomInset: CGFloat
    ) -> MKMapRect {
        guard let viewportSize,
              viewportSize.width.isFinite, viewportSize.height.isFinite,
              topInset.isFinite, bottomInset.isFinite,
              viewportSize.width > 0, topInset > 0, bottomInset >= 0,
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
        guard headerHeight.isFinite, headerHeight > 0,
              (rect.minY - headerHeight).isFinite,
              (rect.height + headerHeight).isFinite else { return rect }

        // Map-point Y increases southward. Expanding north shifts the route
        // down by half the header height after fitting, centering it between
        // the header and bottom controls for both tall and wide routes.
        return MKMapRect(
            x: rect.minX,
            y: rect.minY - headerHeight,
            width: rect.width,
            height: rect.height + headerHeight
        )
    }
}
