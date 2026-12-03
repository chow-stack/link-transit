import SwiftUI

/// Custom arrowhead view for directional indicators
struct ArrowheadView: View {
    let color: Color
    let size: CGSize
    
    var body: some View {
        Path { path in
            let width = size.width
            let height = size.height
            
            // Arrowhead pointing up: triangle shape
            path.move(to: CGPoint(x: width / 2, y: 0)) // Top point
            path.addLine(to: CGPoint(x: 0, y: height)) // Bottom left
            path.addLine(to: CGPoint(x: width, y: height)) // Bottom right
            path.closeSubpath()
        }
        .fill(color)
        .frame(width: size.width, height: size.height)
    }
}

/// Bus annotation with circular design (no timer)
struct BusAnnotationView: View {
    let routeShortName: String
    let routeColor: Color
    let heading: Double?
    /// The bus missed a report. It is drawn faded so riders do not trust its
    /// position as much as a live bus.
    var isDelayed: Bool = false
    let onTap: () -> Void
    
    var body: some View {
        ZStack {
            // Bus circle and icon (stays upright, no rotation)
            ZStack {
                // White background circle
                Circle()
                    .fill(.white)
                    .frame(width: 32, height: 32)
                
                // Colored thick outline
                Circle()
                    .stroke(routeColor, lineWidth: 4)
                    .frame(width: 32, height: 32)
                
                // Bus icon (stays upright)
                Image(systemName: "bus.fill")
                    // Fixed on purpose: the glyph must fit the fixed-size marker.
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(routeColor)
            }
            // One shadow on the flattened circle. The arrow has a white
            // outline instead, so it needs no shadow pass of its own.
            .compositingGroup()
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            
            // Directional arrow indicator (only shown when heading is available)
            // Arrow rotates independently while bus stays upright
            if let headingValue = heading {
                ZStack {
                    // White outline layer (slightly larger, creates thin white outline effect)
                    ArrowheadView(color: .white, size: CGSize(width: 14, height: 12))
                    
                    // Colored arrowhead fill layer (on top, slightly smaller)
                    ArrowheadView(color: routeColor, size: CGSize(width: 12, height: 10))
                }
                .offset(y: -20) // Position arrow above the circle, pointing outward
                .rotationEffect(.degrees(headingValue)) // Rotate only the arrow
            }
        }
        .opacity(isDelayed ? 0.45 : 1)
        .animation(.easeInOut(duration: 0.3), value: isDelayed)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Route \(routeShortName) bus")
        .accessibilityValue(isDelayed ? "Location may be out of date" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
        // `.simultaneousGesture` (not `.onTapGesture`) so a touch that starts on a bus
        // doesn't claim exclusivity and block the map's own pinch/pan gesture recognizers.
        .simultaneousGesture(
            TapGesture().onEnded {
                let generator = UIImpactFeedbackGenerator(style: .light)
                generator.impactOccurred()

                onTap()
            }
        )
    }
}

#Preview {
    ZStack {
        Color.gray.opacity(0.3)
            .ignoresSafeArea()
        
        VStack(spacing: 50) {
            // Different route numbers with headings
            HStack(spacing: 35) {
                VStack(spacing: 8) {
                    BusAnnotationView(routeShortName: "1", routeColor: Color(red: 0.8, green: 0.2, blue: 0.2), heading: 0, onTap: {})
                    Text("Route 1 (N)").font(.caption2).foregroundStyle(.white)
                }
                VStack(spacing: 8) {
                    BusAnnotationView(routeShortName: "6", routeColor: Color(red: 1.0, green: 0.6, blue: 0.0), heading: 90, onTap: {})
                    Text("Route 6 (E)").font(.caption2).foregroundStyle(.white)
                }
                VStack(spacing: 8) {
                    BusAnnotationView(routeShortName: "9", routeColor: Color(red: 0.2, green: 0.4, blue: 0.9), heading: 180, onTap: {})
                    Text("Route 9 (S)").font(.caption2).foregroundStyle(.white)
                }
            }
            
            // More route numbers with different headings
            HStack(spacing: 35) {
                BusAnnotationView(routeShortName: "3E", routeColor: Color(red: 0.3, green: 0.7, blue: 0.3), heading: 270, onTap: {})
                BusAnnotationView(routeShortName: "12", routeColor: Color(red: 0.6, green: 0.2, blue: 0.8), heading: 45, onTap: {})
                BusAnnotationView(routeShortName: "2W", routeColor: Color(red: 0.0, green: 0.7, blue: 0.8), heading: nil, onTap: {})
                BusAnnotationView(routeShortName: "4S", routeColor: Color(red: 0.9, green: 0.3, blue: 0.5), heading: 120, isDelayed: true, onTap: {})
            }
        }
        .padding(40)
    }
}
