import SwiftUI
import MapKit
import SwiftData

struct ContentView: View {
    @Binding var selectedTab: MainContainerView.MainTab
    @Environment(LocationManager.self) private var locationManager
    @Environment(DataSyncService.self) private var dataSyncService
    @Environment(RouteFilterStore.self) private var filterStore
    @Environment(FavoriteStore.self) private var favoriteStore
    @Environment(NotificationService.self) private var notificationService
    @Environment(AlertsService.self) private var alertsService
    @Environment(NetworkMonitor.self) private var networkMonitor
    @Environment(\.modelContext) private var modelContext
    @State private var viewModel: MapViewModel?
    @Environment(MapNavigationService.self) private var mapNavigationService
    /// Opens on IU's campus core, not on every stop in the county, so a new
    /// rider without location sees readable stops they know.
    @State private var cameraPosition: MapCameraPosition = .region(Self.campusRegion)
    @State private var hasInitiallyPositioned = false
    @State private var showingAlertsSheet = false
    /// The map's live heading, for the compass. A separate observable
    /// object, so a rotating map redraws only the compass, not the map.
    @State private var mapHeading = MapHeadingModel()
    @State private var selectedStop: Stop?
    @State private var selectedBus: EnrichedVehicle?
    @State private var showingSearch = false
    /// What to do once the search sheet has closed. Presenting the stop sheet
    /// only after it closes avoids two sheets fighting over the screen.
    @State private var pendingSearchPick: SearchPick?
    /// The place from the last place search, shown as a pin until cleared.
    @State private var searchedPlace: SearchedPlace?
    /// The one or two stops nearest `searchedPlace`, nearest first.
    @State private var searchedPlaceStops: [Stop] = []
    /// True when the map shows a small area (a few blocks), so stop names
    /// fit under the dots. Updated when the camera stops moving.
    @State private var showsStopNames = false
    @State private var isLoading = true
    @State private var hasInitialized = false
    @State private var staticDataLoadFailed = false
    @State private var loadingPhase: AppLoadingPhase = .loadingRoutes
    
    var body: some View {
        ZStack {
            if isLoading {
                AppLaunchLoadingView(phase: loadingPhase)
                    .transition(.opacity)
            } else if staticDataLoadFailed {
                dataLoadFailureView
            } else {
                // Always show mapContent when buses exist (even if filtered),
                // so users can access the filter button to reselect routes
                if viewModel?.hasNoBuses == true {
                    NoBusesView()
                        .transition(.opacity)
                } else {
                    mapContent
                }
            }
        }
        .animation(.easeInOut(duration: 0.3), value: isLoading)
        .animation(.easeInOut(duration: 0.3), value: networkMonitor.isConnected)
        .onAppear {
            // Initialize view model with data sync service, filter store, and favorite store
            if viewModel == nil {
                viewModel = MapViewModel(dataSyncService: dataSyncService, filterStore: filterStore, favoriteStore: favoriteStore)
            }
            
            startLocationIfAuthorized()
            locationManager.startUpdatingHeading()
            positionMapAtCurrentLocationIfNeeded()
            
            // Set up map navigation callback
            mapNavigationService.navigateToStop = { stop in
                self.navigateToStop(stop)
            }
            
            // If already initialized, skip loading screen
            if hasInitialized {
                isLoading = false
            }
            
            // Check for pending navigation when view appears and map is ready
            checkPendingNavigation()
        }
        .onChange(of: isLoading) { oldValue, newValue in
            // When map finishes loading, check for pending navigation
            if !newValue {
                checkPendingNavigation()
            }
        }
        .task(id: MapSnapshotRefreshToken(
            dataVersion: dataSyncService.dataVersion,
            enabledRouteIds: filterStore.enabledRouteIds,
            favoritesOnly: favoriteStore.showFavoritesOnly,
            favoritesRevision: favoriteStore.revision,
            focusedRouteId: viewModel?.focusedRouteId
        )) {
            viewModel?.rebuildMapSnapshot()
        }
        .task(id: LocationCoordinateToken(locationManager.userLocation)) {
            positionMapAtCurrentLocationIfNeeded()
        }
        .task(id: dataSyncService.tripUpdatesGeneration) {
            guard notificationService.isInitialized,
                  dataSyncService.tripUpdatesGeneration != nil else { return }
            await notificationService.refreshNotifications()
        }
        .task {
            // Only run initialization once
            guard !hasInitialized else { return }
            await loadDataWithPhases()
            // Only mark launch complete after bundled static data actually loaded.
            // This keeps reconnection/retry paths available if resource loading fails.
            hasInitialized = !dataSyncService.routes.isEmpty
        }
        .onChange(of: networkMonitor.isConnected) { oldValue, newValue in
            // When connection is restored, automatically retry if we were stuck
            if newValue && !oldValue {
                if !isLoading && !staticDataLoadFailed {
                    // App is running - refresh realtime data only
                    Task {
                        await viewModel?.refresh()
                    }
                }
            }
        }
        .sheet(item: $selectedStop) { stop in
            if let vm = viewModel {
                StopDetailsSheetLoader(
                    viewModel: vm,
                    stop: stop
                )
            }
        }
        .sheet(item: $selectedBus) { bus in
            if let vm = viewModel {
                BusInfoSheetLoader(viewModel: vm, bus: bus)
            }
        }
        .sheet(isPresented: $showingSearch, onDismiss: runPendingSearchPick) {
            SearchSheet(
                onPickStop: { stop in
                    pendingSearchPick = .stop(stop)
                    showingSearch = false
                },
                onPickPlace: { place in
                    pendingSearchPick = .place(place)
                    showingSearch = false
                }
            )
        }
        .sheet(isPresented: $showingAlertsSheet) {
            AlertsDetailSheet(alertsService: alertsService)
        }
    }
    
    // MARK: - Map Content
    
    private var mapContent: some View {
        ZStack {
            // Main map view
            GeometryReader { geometry in
                MapReader { mapProxy in
                Map(position: $cameraPosition) {
                // User location, with a heading cone like Google Maps
                if let userLocation = locationManager.userLocation {
                    Annotation("", coordinate: userLocation) {
                        UserLocationAnnotationView(heading: locationManager.heading)
                    }
                }

                // Searched place and the stops nearest to it
                if let searchedPlace {
                    ForEach(searchedPlaceStops) { stop in
                        MapCircle(center: stop.coordinate, radius: 28)
                            .foregroundStyle(Color.brand.opacity(0.18))
                            .stroke(Color.brand, lineWidth: 2)
                    }
                    Marker(searchedPlace.name, systemImage: "building.2.fill", coordinate: searchedPlace.coordinate)
                        .tint(Color.brand)
                }

                // Route polylines (colored lines for each route)
                ForEach(viewModel?.routePolylines ?? []) { polyline in
                    MapPolyline(coordinates: polyline.coordinates)
                        .stroke(polyline.color, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }

                // Stop annotations (color-coded by route)
                // Names show only at close zoom. MapKit draws the title under
                // the dot and hides titles that would overlap.
                ForEach(viewModel?.stops ?? []) { stopWithColor in
                    Annotation(
                        showsStopNames ? StopLabel.shortName(stopWithColor.name) : "",
                        coordinate: stopWithColor.coordinate
                    ) {
                        StopAnnotationView(
                            stop: stopWithColor.stop,
                            routeColors: stopWithColor.routeColors,
                            routeShortNames: stopWithColor.routeShortNames
                        ) { tapOffset in
                            // MapKit draws stops above buses, so a bus at a
                            // stop gets the stop's tap. The bus wins.
                            if let bus = busUnderStopTap(at: stopWithColor.coordinate, offset: tapOffset, proxy: mapProxy) {
                                self.navigateToBus(bus)
                            } else {
                                self.navigateToStop(stopWithColor.stop)
                            }
                        }
                    }
                }

                // Bus vehicle annotations with route colors
                ForEach(viewModel?.enrichedVehicles ?? []) { vehicle in
                    Annotation("", coordinate: vehicle.coordinate) {
                        BusAnnotationView(
                            routeShortName: vehicle.routeShortName,
                            routeColor: vehicle.routeColor,
                            heading: vehicle.vehicle.heading,
                            isDelayed: vehicle.freshness == .delayed,
                            onTap: {
                                self.navigateToBus(vehicle)
                            }
                        )
                    }
                }
            }
            // Muted map: Apple's style for information-rich maps. The route
            // lines and stops carry the color; the base map steps back.
            .mapStyle(.standard(emphasis: .muted))
            .onMapCameraChange(frequency: .continuous) { context in
                mapHeading.update(with: context.camera)
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                let show = StopLabel.isCloseZoom(context.region)
                if show != showsStopNames { showsStopNames = show }
            }
            // The location button and compass are Link's own controls in the
            // top row, in the same glass as the others. No scale bar: riders
            // read stops, not miles.
            .mapControls { }
            .safeAreaInset(edge: .top) {
                // The control row, then one notice when live data is not live.
                VStack(spacing: 0) {
                    statusBar
                    MapStatusNotice()
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // The "find" cluster, where the thumb is: favorite route
                // chips, then the search bar, right above the tab bar. The
                // search bar has a fixed height whether or not a place is
                // pinned, so clearing the pin never moves the camera.
                VStack(spacing: 0) {
                if let viewModel {
                    FavoriteRouteChips(viewModel: viewModel)
                }
                MapSearchBar(
                    place: searchedPlace,
                    onSearch: { showingSearch = true },
                    onShowPlace: { if let searchedPlace { showSearchedPlace(searchedPlace) } },
                    onClearPlace: clearSearchedPlace
                )
                .padding(.horizontal, 32)
                .padding(.top, Space.xs)
                .padding(.bottom, Space.sm)
                }
            }
            .overlay(alignment: .top) {
                // Alerts banner as overlay - slides in/out as notification
                AlertsBannerView(
                    alertsService: alertsService,
                    onTap: {
                        showingAlertsSheet = true
                    },
                    onDismiss: {
                        alertsService.dismissAlerts()
                    }
                )
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .zIndex(1000) // Ensure it's on top
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
                }
            }
            
            // All routes filtered message
            // Show when buses exist but all routes are filtered out
            if shouldShowFilteredRoutesMessage {
                allRoutesFilteredMessage
            }
        }
    }
    
    /// Check if we should show the "all routes filtered" message
    private var shouldShowFilteredRoutesMessage: Bool {
        guard let viewModel = viewModel else { return false }
        // Show message when:
        // 1. There are actual buses running (unfiltered)
        // 2. But no filtered vehicles are shown (all routes deselected)
        // 3. And not all routes are selected (filters are active)
        return !dataSyncService.vehicles.isEmpty &&
               viewModel.enrichedVehicles.isEmpty &&
               !viewModel.allFilteredRoutesSelected
    }
    
    /// Message shown when all routes are filtered out
    private var allRoutesFilteredMessage: some View {
        VStack(spacing: 16) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .scaledFont(size: 48, relativeTo: .largeTitle)
                .foregroundStyle(.secondary)
            
            VStack(spacing: 6) {
                Text("All Routes Hidden")
                    .font(.headline)
                    .foregroundStyle(.primary)
                
                Text("Turn on routes in the Routes tab to see buses.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            
            Button {
                selectedTab = .routes
            } label: {
                Text("Choose Routes")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(
                        Capsule()
                            .fill(Color.brand)
                    )
            }
            .padding(.top, 4)
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.1), radius: 12, x: 0, y: 6)
        )
        .padding(.horizontal, 40)
    }
    
    // MARK: - Data Loading
    
    /// Load data optimized for speed with progress feedback
    /// Idempotent: services check their own initialization state, so this runs quickly if already initialized
    /// Dismisses loading screen immediately after static data loads, allowing UI to proceed while realtime data and other services initialize in background
    private func loadDataWithPhases() async {
        // Phase 1: Loading routes
        loadingPhase = .loadingRoutes
        staticDataLoadFailed = false
        
        // Initialize data sync FIRST (loads static data only - realtime runs in background)
        // DataSyncService will skip if already initialized
        guard let vm = viewModel else {
            // If no viewModel, ensure loading screen dismisses
            isLoading = false
            return
        }
        await vm.initialize()

        // Initialize stores with loaded routes
        // Initialize critical services in parallel (needed for map to display)
        // Services will skip if already initialized
        // Capture modelContext to avoid Sendable warnings
        let context = modelContext
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in
                await favoriteStore.initialize(modelContext: context)
            }
            group.addTask { @MainActor in
                await filterStore.initialize(modelContext: context, routes: dataSyncService.routes)
            }
        }

        guard dataSyncService.isStaticDataReady else {
            staticDataLoadFailed = true
            isLoading = false
            return
        }

        loadingPhase = .complete
        hasInitialized = true

        withAnimation(.easeInOut(duration: 0.25)) {
            isLoading = false
        }
        
        // Initialize non-critical services in background after loading screen dismisses
        // These don't block the UI and can complete asynchronously
        Task { @MainActor in
            await notificationService.initialize(modelContext: context, dataSyncService: dataSyncService)
        }
    }
    
    // MARK: - UI Components
    
    /// The one control row over the map, like Apple Maps. Leading: what is
    /// going on (alerts, then the hidden-routes chip while routes are
    /// hidden). Trailing: the map tools (my location, and the compass under
    /// it only while the map is rotated). Every control is 44 pt high.
    ///
    /// There is no "updated 3s ago" pill: a ticking clock is noise while data
    /// is live, and `MapStatusNotice` says so when it is not.
    private var statusBar: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            alertsButton
                .fixedSize()

            if viewModel?.isRouteFilterActive == true {
                activeFilterChip
                    .fixedSize()
                    .transition(.scale(scale: 0.85, anchor: .leading).combined(with: .opacity))
            }

            Spacer(minLength: 0)

            locationButton
                // The compass appears only while the map is rotated. It
                // hangs under the location button without pushing the
                // notice or the map down.
                .overlay(alignment: .top) {
                    MapCompassButton(model: mapHeading, onReset: resetHeading)
                        .offset(y: 44 + Space.sm)
                }
        }
        .animation(.snappy(duration: 0.25), value: viewModel?.isRouteFilterActive)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.sm)
        // Map chrome stays one line, like system bars. Past this size the
        // Large Content Viewer shows each control enlarged on long press.
        .lineLimit(1)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// Centers the map on the rider. Asks for permission first if the
    /// rider has not chosen yet, or opens iOS Settings if they said no.
    private var locationButton: some View {
        Button {
            switch locationManager.authorizationStatus {
            case .notDetermined:
                locationManager.requestPermission()
            case .denied, .restricted:
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            default:
                guard let location = locationManager.userLocation else {
                    locationManager.startUpdatingLocation()
                    return
                }
                withAnimation(.smooth) {
                    cameraPosition = .region(MKCoordinateRegion(
                        center: location,
                        span: MKCoordinateSpan(latitudeDelta: 0.012, longitudeDelta: 0.012)
                    ))
                }
            }
        } label: {
            Image(systemName: locationManager.isAuthorized ? "location" : "location.slash")
                .font(.body.weight(.semibold))
                .foregroundStyle(locationManager.isAuthorized ? Color.brand : Color.secondary)
                .frame(width: 44, height: 44)
                .floatingControl(in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locationManager.isAuthorized ? "Show my location" : "Turn on location")
        .accessibilityShowsLargeContentViewer()
    }

    /// Turns the map back to north, keeping its center and zoom.
    private func resetHeading() {
        guard let camera = mapHeading.camera else { return }
        withAnimation(.smooth) {
            cameraPosition = .camera(MapCamera(
                centerCoordinate: camera.centerCoordinate,
                distance: camera.distance,
                heading: 0,
                pitch: camera.pitch
            ))
        }
    }

    // MARK: - Route filter controls

    /// "3 routes", "Favorites", "No routes": what the saved filter shows, in
    /// words. Same count as the filter sheet.
    private var filterChipTitle: String {
        let count = viewModel?.shownRouteCount ?? 0
        if let agency = viewModel?.soleShownAgency {
            return agency.displayName
        }
        if favoriteStore.showFavoritesOnly {
            let favorites = favoriteStore.favoriteRouteIds.count
            if count == favorites { return "Favorites" }
            return count == 1 ? "1 favorite" : "\(count) favorites"
        }
        switch count {
        case 0: return "No routes"
        case 1: return "1 route"
        default: return "\(count) routes"
        }
    }

    /// Shown only while routes are hidden, so a rider never wonders where a
    /// bus went. The title opens the Routes tab; the x shows every route
    /// again in one tap.
    private var activeFilterChip: some View {
        HStack(spacing: 0) {
            Button {
                selectedTab = .routes
            } label: {
                Text(filterChipTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.brand)
                    .monospacedDigit()
                    .padding(.leading, Space.md + Space.xxs)
                    .padding(.trailing, Space.xxs)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Route filter, \(filterChipTitle) shown")
            .accessibilityHint("Opens Routes")

            Button {
                viewModel?.clearRouteFilter()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Show all routes")
        }
        .buttonStyle(.plain)
        .floatingControl(in: Capsule())
        .sensoryFeedback(.selection, trigger: viewModel?.isRouteFilterActive)
        .accessibilityShowsLargeContentViewer {
            Label(filterChipTitle, systemImage: "line.3.horizontal.decrease")
        }
    }

    /// Opens Service Alerts. With alerts: the top severity's icon and color
    /// and the count. Without: a quiet check and no number, because "0" is
    /// a code, not news.
    private var alertsButton: some View {
        let count = alertsService.activeAlertCount
        let top = alertsService.alerts.filter(\.isActive).sortedBySeverity().first
        return Button {
            showingAlertsSheet = true
        } label: {
            HStack(spacing: Space.sm) {
                Image(systemName: top?.level.icon ?? "checkmark.circle")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(top?.level.color ?? Color.secondary)

                if count > 0 {
                    Text("\(count)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
            }
            .padding(.horizontal, Space.md)
            .frame(minWidth: 44, minHeight: 44)
            .floatingControl(in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer()
        .accessibilityLabel(count == 0 ? "Service alerts, none" : "Service alerts, \(count) active")
    }

    /// Removes the searched place's pin and rings. The camera stays where
    /// the rider left it.
    private func clearSearchedPlace() {
        searchedPlace = nil
        searchedPlaceStops = []
    }

    /// Bundled GTFS failure state. Network connectivity cannot repair a missing
    /// or malformed app resource, so this is intentionally not an offline view.
    private var dataLoadFailureView: some View {
        VStack(spacing: 20) {
            Image(systemName: "wifi.slash")
                .scaledFont(size: 64, relativeTo: .largeTitle)
                .foregroundStyle(.secondary)
            
            VStack(spacing: 8) {
                Text("Unable to Load Transit Data")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.primary)
                
                Text("The bundled transit data could not be read. Please restart the app or install the latest version.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, min(40, UIScreen.main.bounds.width * 0.1))
            }
            
            // Retry button
            Button {
                // Retry initialization when user taps
                Task {
                    await loadDataWithPhases()
                }
            } label: {
                Text("Retry")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 32)
                    .padding(.vertical, 12)
                    .background(
                        Capsule()
                            .fill(Color.brand)
                    )
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.canvas)
        .transition(.opacity)
    }
    
    // MARK: - Helper Methods

    /// Location permission is requested in onboarding or from Settings. The map
    /// only starts location/heading updates after the user has opted in.
    private func startLocationIfAuthorized() {
        if locationManager.isAuthorized {
            locationManager.startUpdatingLocation()
        }
    }

    /// React to the observable location value instead of polling it. Only moves
    /// the camera once; location updates themselves keep running afterward so
    /// the blue dot and its heading cone stay live as the user moves.
    private func positionMapAtCurrentLocationIfNeeded() {
        guard !hasInitiallyPositioned, let location = locationManager.userLocation else { return }
        hasInitiallyPositioned = true
        // A rider far from Bloomington (at home over break, say) would see
        // an empty map, so the map stays on campus.
        let campus = CLLocation(latitude: Self.campusRegion.center.latitude, longitude: Self.campusRegion.center.longitude)
        let here = CLLocation(latitude: location.latitude, longitude: location.longitude)
        guard here.distance(from: campus) < Self.serviceAreaRadius else { return }
        let span = MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
        cameraPosition = .region(MKCoordinateRegion(center: location, span: span))
    }

    /// Indiana Memorial Union to Wells Library, with downtown at the edge.
    private static let campusRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 39.1690, longitude: -86.5200),
        span: MKCoordinateSpan(latitudeDelta: 0.025, longitudeDelta: 0.025)
    )

    /// Farther than this from campus, the first camera stays on campus.
    /// Wide enough to cover every Bloomington Transit route.
    private static let serviceAreaRadius: CLLocationDistance = 25_000

    /// Runs after the search sheet closes: move the map and open a stop.
    private func runPendingSearchPick() {
        guard let pick = pendingSearchPick else { return }
        pendingSearchPick = nil
        switch pick {
        case .stop(let stop):
            searchedPlace = nil
            searchedPlaceStops = []
            focusMap(on: [stop.coordinate])
            navigateToStop(stop)
        case .place(let place):
            searchedPlace = place
            searchedPlaceStops = place.nearestStops(in: dataSyncService.unifiedStops.map(\.stop))
            showSearchedPlace(place)
        }
    }

    private func showSearchedPlace(_ place: SearchedPlace) {
        focusMap(on: [place.coordinate] + searchedPlaceStops.map(\.coordinate))
        if let nearest = searchedPlaceStops.first {
            navigateToStop(nearest)
        }
    }

    /// Fits the map to the coordinates, in the top half of the screen, so the
    /// half-height stop sheet does not cover them.
    private func focusMap(on coordinates: [CLLocationCoordinate2D]) {
        guard let first = coordinates.first else { return }
        var minLat = first.latitude, maxLat = first.latitude
        var minLon = first.longitude, maxLon = first.longitude
        for c in coordinates {
            minLat = min(minLat, c.latitude); maxLat = max(maxLat, c.latitude)
            minLon = min(minLon, c.longitude); maxLon = max(maxLon, c.longitude)
        }
        let latSpan = max((maxLat - minLat) * 1.8, 0.005)
        let lonSpan = max((maxLon - minLon) * 1.8, 0.005)
        // Shift the center south so the points sit in the top half.
        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2 - latSpan * 0.45,
            longitude: (minLon + maxLon) / 2
        )
        withAnimation {
            cameraPosition = .region(MKCoordinateRegion(
                center: center,
                span: MKCoordinateSpan(latitudeDelta: latSpan * 2, longitudeDelta: lonSpan)
            ))
        }
    }

    /// Present stop information through one source of truth. Using item-based
    /// sheet state avoids a separate Boolean/selection transaction and does not
    /// couple first presentation to an expensive MapKit camera render.
    ///
    /// Every entry point (map dot, search, favorites, alert tap) comes
    /// through here, so this is where a GTFS stop becomes its physical stop.
    private func navigateToStop(_ stop: Stop) {
        selectedStop = dataSyncService.unifiedStop(for: stop.id)?.stop ?? stop
    }
    
    /// Check for pending navigation and execute it if conditions are met
    private func checkPendingNavigation() {
        // Only proceed if:
        // 1. Map is loaded (not in loading state)
        // 2. We're on the map tab
        // 3. There's a pending stop
        guard !isLoading,
              selectedTab == .map,
              let pendingStop = mapNavigationService.pendingStop else {
            return
        }
        
        // Clear pending stop immediately to prevent duplicate navigation
        mapNavigationService.pendingStop = nil
        
        navigateToStop(pendingStop)
    }
    
    /// Present bus information without making sheet construction wait for a
    /// first-use MapKit zoom/render pass.
    private func navigateToBus(_ bus: EnrichedVehicle) {
        selectedBus = bus
    }

    /// The bus drawn under a tap that landed on a stop marker, if any.
    ///
    /// SwiftUI Map has no z-order for annotations, and stops are drawn over
    /// buses. A rider who taps a bus sitting at a stop means the bus, so
    /// look for one under the finger. `offset` is the tap's distance from
    /// the stop marker's center. Both markers use the same anchor and about
    /// the same size, so screen points compare directly.
    private func busUnderStopTap(
        at stopCoordinate: CLLocationCoordinate2D,
        offset: CGSize,
        proxy: MapProxy
    ) -> EnrichedVehicle? {
        guard let stopPoint = proxy.convert(stopCoordinate, to: .local) else { return nil }
        let tap = CGPoint(x: stopPoint.x + offset.width, y: stopPoint.y + offset.height)
        // The bus circle is 32pt; a little slack for a finger.
        let hitRadius: CGFloat = 22
        return (viewModel?.enrichedVehicles ?? [])
            .compactMap { bus -> (EnrichedVehicle, CGFloat)? in
                guard let point = proxy.convert(bus.coordinate, to: .local) else { return nil }
                let distance = hypot(point.x - tap.x, point.y - tap.y)
                return distance <= hitRadius ? (bus, distance) : nil
            }
            .min { $0.1 < $1.1 }?
            .0
    }
    
}

// MARK: - Helper Views

/// Loader view for stop details sheet that fetches arrivals asynchronously
struct StopDetailsSheetLoader: View {
    let viewModel: MapViewModel
    /// The physical stop (see `UnifiedStop`), or a plain stop.
    let stop: Stop
    @State private var arrivals: [Arrival] = []
    @State private var servingRoutes: [Route] = []
    @State private var schedule: [StopScheduleRoute] = []
    @State private var hasLoaded = false

    private var group: UnifiedStop? {
        viewModel.dataSyncService.unifiedStop(for: stop.id)
    }

    var body: some View {
        Group {
            if !hasLoaded {
                StopLoadingView(stopName: stop.name)
                    .transition(.opacity)
            } else {
                StopDetailsSheet(
                    stop: stop,
                    memberIds: group?.memberIds,
                    agencies: group?.agencies,
                    arrivals: arrivals,
                    servingRoutes: servingRoutes,
                    schedule: schedule,
                    hasRealtimeFeed: isRealtimeFeedFresh
                )
                    .transition(.opacity)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task(id: viewModel.dataSyncService.tripUpdatesGeneration) {
            let data = viewModel.dataSyncService
            if let group {
                // Enough per member that a route filter still has rows.
                arrivals = await data.upcomingArrivals(at: group, perMember: 15)
                if servingRoutes.isEmpty { servingRoutes = data.routes(for: group) }
                if schedule.isEmpty { schedule = data.todaySchedule(at: group) }
            } else {
                arrivals = await viewModel.getArrivals(for: stop.id)
                if servingRoutes.isEmpty { servingRoutes = data.stopTimesService.getRoutesForStop(stop.id) }
                if schedule.isEmpty { schedule = data.stopTimesService.getTodaySchedule(for: stop.id) }
            }
            withAnimation(.easeInOut(duration: 0.25)) {
                hasLoaded = true
            }
        }
    }

    private var isRealtimeFeedFresh: Bool {
        guard let generation = viewModel.dataSyncService.tripUpdatesGeneration else { return false }
        return Date().timeIntervalSince(generation) < 180
    }
}

/// Loader view for bus info sheet that fetches bus data asynchronously
struct BusInfoSheetLoader: View {
    let viewModel: MapViewModel
    let bus: EnrichedVehicle
    @State private var busInfo: BusInfo?
    @State private var displayedBus: EnrichedVehicle?
    @State private var isLost = false
    @State private var hasLoaded = false
    
    var body: some View {
        Group {
            if !hasLoaded {
                BusLoadingView(
                    routeShortName: bus.routeShortName,
                    routeLongName: bus.routeLongName,
                    routeColor: bus.routeColor
                )
                .transition(.opacity)
            } else if let busInfo = busInfo {
                BusInfoSheet(bus: displayedBus ?? bus, busInfo: busInfo, isLost: isLost)
                    .transition(.opacity)
            } else {
                // Error state
                ContentUnavailableView(
                    "Can't Load This Bus",
                    systemImage: "bus",
                    description: Text("Close this and try again in a moment.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task(id: BusInfoRefreshToken(
            dataVersion: viewModel.dataSyncService.dataVersion,
            tripGeneration: viewModel.dataSyncService.tripUpdatesGeneration
        )) {
            // A bus that left the feed (ghost-bus rule) keeps its last data on
            // screen, marked as no longer reporting, instead of closing the sheet.
            let liveBus = viewModel.dataSyncService.enrichedVehicles().first(where: { $0.id == bus.id })
            isLost = liveBus == nil
            let currentBus = liveBus ?? displayedBus ?? bus
            displayedBus = currentBus
            busInfo = await viewModel.getBusInfo(for: currentBus)
            withAnimation(.easeInOut(duration: 0.25)) {
                hasLoaded = true
            }
        }
    }
}

private struct BusInfoRefreshToken: Hashable {
    let dataVersion: Int
    let tripGeneration: Date?
}

/// A search result waiting for the search sheet to close.
private enum SearchPick {
    case stop(Stop)
    case place(SearchedPlace)
}

private struct MapSnapshotRefreshToken: Hashable {
    let dataVersion: Int
    let enabledRouteIds: Set<String>
    let favoritesOnly: Bool
    let favoritesRevision: Int
    let focusedRouteId: String?
}

private struct LocationCoordinateToken: Hashable {
    let latitude: CLLocationDegrees?
    let longitude: CLLocationDegrees?

    init(_ coordinate: CLLocationCoordinate2D?) {
        latitude = coordinate?.latitude
        longitude = coordinate?.longitude
    }
}

#Preview {
    struct PreviewWrapper: View {
        @State private var selectedTab: MainContainerView.MainTab = .map
        @State private var mapNavigationService = MapNavigationService()
        
        var body: some View {
            ContentView(selectedTab: $selectedTab)
            .environment(LocationManager())
            .environment(DataSyncService())
            .environment(RouteFilterStore())
            .environment(FavoriteStore())
            .environment(NotificationService())
            .environment(AlertsService())
            .environment(mapNavigationService)
        }
    }
    
    return PreviewWrapper()
}

// MARK: - Compass

/// The map's heading, written on every camera change. Only the compass
/// reads `heading`, so only the compass redraws while the map turns.
@Observable
final class MapHeadingModel {
    private(set) var heading: Double = 0
    /// The last camera, for "back to north". Not observed: nothing draws it.
    @ObservationIgnored private(set) var camera: MapCamera?

    func update(with camera: MapCamera) {
        self.camera = camera
        // Write only when it changes enough to see, so a pan does not
        // redraw the compass.
        let new = camera.heading
        if abs(new - heading) > 0.5 { heading = new }
    }

    /// True while the map is turned away from north.
    var isRotated: Bool {
        let offNorth = min(heading, 360 - heading)
        return offNorth > 2
    }
}

/// A compass in the map-control style. It appears only while the map is
/// rotated, points north, and turns the map back to north when tapped.
struct MapCompassButton: View {
    let model: MapHeadingModel
    let onReset: () -> Void

    var body: some View {
        Group {
            if model.isRotated {
                Button(action: onReset) {
                    // "N" with a pointer, like Apple's compass, so it never
                    // reads as the location arrow beside it.
                    VStack(spacing: 0) {
                        Image(systemName: "arrowtriangle.up.fill")
                            .scaledFont(size: 7, weight: .bold, relativeTo: .footnote)
                            .foregroundStyle(Color.statusSevere)
                        Text("N")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.primary)
                    }
                    .rotationEffect(.degrees(-model.heading))
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .frame(width: 44, height: 44)
                        .floatingControl(in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Compass")
                .accessibilityHint("Turns the map to face north")
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.2), value: model.isRotated)
    }
}
