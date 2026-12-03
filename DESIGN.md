---
name: Link
description: Live bus map for Bloomington, Indiana. Quiet native chrome; route colors are the signage.
colors:
  brand: "#4C6EF5"
  brand-dark: "#5A7BFA"
  canvas: "#F2F2F7"
  canvas-dark: "#000000"
  surface: "#FFFFFF"
  surface-dark: "#1C1C1E"
  surface-inset: "#F2F2F7"
  surface-inset-dark: "#2C2C2E"
  hairline: "rgba(60, 60, 67, 0.29)"
  status-severe: "#FF3B30"
  status-warning: "#FF9500"
  status-live: "#34C759"
  favorite: "#FF2D55"
  agency-iu: "#990000"
  agency-iu-dark: "#B31B1B"
  agency-bt: "#176E42"
  agency-bt-dark: "#1F8A54"
  status-info: "rgba(60, 60, 67, 0.6)"
typography:
  display:
    fontFamily: "SF Pro (system), Large Title text style"
    fontSize: "34pt"
    fontWeight: 700
  headline:
    fontFamily: "SF Pro (system), Headline text style"
    fontSize: "17pt"
    fontWeight: 600
  body:
    fontFamily: "SF Pro (system), Body text style"
    fontSize: "17pt"
    fontWeight: 400
  label:
    fontFamily: "SF Pro (system), Caption text style"
    fontSize: "12pt"
    fontWeight: 400
  route-number:
    fontFamily: "SF Pro (system), Headline or Caption text style"
    fontSize: "17pt / 12pt compact"
    fontWeight: 700
    fontFeature: "tnum"
  countdown:
    fontFamily: "SF Pro Rounded (system), Title 2 text style"
    fontSize: "22pt"
    fontWeight: 700
    fontFeature: "tnum"
rounded:
  badge: "8pt"
  control: "10pt"
  card: "16pt"
  capsule: "9999pt"
spacing:
  xxs: "2pt"
  xs: "4pt"
  sm: "8pt"
  md: "12pt"
  lg: "16pt"
  xl: "20pt"
  xxl: "24pt"
  xxxl: "32pt"
components:
  card:
    backgroundColor: "{colors.surface}"
    rounded: "{rounded.card}"
    padding: "{spacing.xl}"
  route-badge:
    textColor: "#FFFFFF"
    typography: "{typography.route-number}"
    rounded: "{rounded.badge}"
    padding: "6pt 10pt"
  route-badge-compact:
    typography: "{typography.route-number}"
    rounded: "{rounded.badge}"
    padding: "4pt 8pt"
  map-control:
    rounded: "{rounded.capsule}"
    height: "44pt"
  tab-bar:
    textColor: "{colors.brand}"
---

# Link Design System

Source of truth in code: `link/Core/DesignSystem/DesignTokens.swift`. This file explains when to use each token.

## Overview

**Creative North Star: "The Transit Sign."**

A good bus sign is quiet until it matters. The pole and the frame are plain. The route number is big, bold and in its color. Link works the same way. The chrome is native iOS and stays out of the way. The route colors and route numbers are the loudest things on screen.

- **Mode:** Operate. Riders check the app for a few seconds, often outdoors and walking. Speed of reading beats expression.
- **Mood:** calm, exact, native. It should feel like an Apple app, not a themed one.
- **Anti-references:** a branded "transit company" look (heavy color bars, logos, crimson washes), dashboards full of cards inside cards, and custom chrome that copies system controls.

## Colors

The system has one accent, the route colors, and a small set of status colors. Everything else is a system color, so light mode, dark mode and Increase Contrast work for free.

### Primary
- **Signal Blue** (`#4C6EF5`, dark `#5A7BFA`, asset `PrimaryAccent`, token `Color.brand`): things you can tap and selected state. The app root sets it as `.tint`, so buttons, toggles, links and the tab bar pick it up without naming it.

### Route colors (data, not theme)
- Each route keeps its agency color from GTFS. Route colors appear on route badges, route lines and bus markers only. Never use a route color for chrome.

### Bus systems
- **IU Crimson** (`#990000`, dark `#B31B1B`, `Color.agencyIU`) and **BT Green** (`#176E42`, dark `#1F8A54`, `Color.agencyBT`). Sources: brand.iu.edu and bloomingtontransit.com. The dark values are a little lighter so the tile does not sink into black.
- Used only as the fill of the two bus-system icons on the Routes tab, so a rider can tell the systems apart at a glance. Never for chrome, text, buttons, or backgrounds.

### Status
- **Severe** (system red, `Color.statusSevere`): service suspended, errors, destructive actions.
- **Warning** (system orange, `Color.statusWarning`): detours, delays, live data paused.
- **Live** (system green, `Color.statusLive`): live data, normal service.
- **Info** (secondary label, `Color.statusInfo`): plain notices. Info is not an alarm, so it has no hue.
- **Favorite** (system pink, `Color.favorite`): the favorite heart only. Pink, as in Apple's apps, so a heart never reads as an error.

### Neutral
- **Canvas** (`systemGroupedBackground`): behind sheets, lists and settings.
- **Surface** (`secondarySystemGroupedBackground`): a card or grouped row on the canvas.
- **Surface Inset** (`tertiarySystemGroupedBackground`): a field or quiet block inside a surface.
- **Hairline** (`separator`): row dividers and the edge of floating controls before iOS 26.

### Named Rules
**The One Tint Rule.** Signal Blue means "you can tap this" or "this is selected". It is never decoration, never a section icon fill for its own sake, and never a background wash.

**The Signage Rule.** Route colors belong to routes, and bus-system colors belong to the two bus-system icons. Any other color comes from the system palette.

**The One Meaning Rule.** Each status color means one thing in every screen.

## Typography

Link uses only the system font (SF Pro) and the iOS text styles, so every size follows Dynamic Type. There is no custom typeface. Character comes from weight and the rounded design variant of SF, not from a new font.

### Hierarchy
- **Large Title** (bold, 34pt): screen titles in navigation bars.
- **Title 2 / Title 3** (bold, 22pt / 20pt): sheet headers and hero numbers.
- **Headline** (semibold, 17pt): card titles, stop names.
- **Body / Callout / Subheadline** (regular, 17 / 16 / 15pt): content and row titles.
- **Footnote / Caption / Caption 2** (regular, 13 / 12 / 11pt): secondary lines, timestamps, legal text.
- **Route Number** (bold, normal width; Headline or Caption; tabular digits): route badges. `Font.routeNumber(compact:)`. A condensed width was tried and dropped: it read as cramped next to the body text.
- **Countdown** (bold, rounded, Title 2; tabular digits): arrival times such as "4 min". Rounded so times read as distinct from labels. `Font.countdown`, `Font.countdownSmall`, always with `.monospacedDigit()`.

### Named Rules
**The No Fixed Size Rule.** Never use `.system(size:)` for text. Use a text style. If a size has no text style (a hero number, a large symbol), use `scaledFont(size:relativeTo:)`, which scales with `@ScaledMetric`. The only fixed size in the app is the bus glyph inside a map marker, and the code says why.

**The Map Chrome Cap.** Controls that float over the map cap text with `.dynamicTypeSize(...)`, stay on one line, and set `.accessibilityShowsLargeContentViewer()` so a long press shows the large version. Sheets and lists never cap.

## Layout

- **Spacing scale:** 4-point steps (`Space.xxs` 2 … `Space.xxxl` 32). Use the scale instead of one-off numbers.
- **Screen margins:** 20pt (`Space.xl`) for custom scroll content. System `List` and `Form` use their own margins.
- **Map:** the map fills the screen. The top safe area holds one control row (the hidden-routes chip while routes are hidden, then "All" and the favorite route chips, scrolling sideways, on the leading side; my location, with the compass under it while rotated, on the trailing side), then at most one status notice. The bottom safe area holds only a short search pill, centered where the thumb is. The system tab bar sits below the search bar. Content never draws under a control by accident.
- **Sheets:** use detents (`.medium`, `.large`) and a `NavigationStack` with an inline title and a Done button on the trailing side.
- **Tab screens:** each tab owns a `NavigationStack` with a large title. The canvas background goes on the content inside the stack, not on the stack itself, or the page renders white.

## Elevation & Depth

Link is flat on the canvas and uses glass only over the map.

- **Cards:** no shadow and no border. A white surface on a grey canvas (light) or a dark grey surface on black (dark) is enough.
- **Map controls (iOS 26+):** Liquid Glass, `glassEffect(.regular.interactive())`. Apple keeps Liquid Glass for controls and navigation, so Link does too.
- **Map controls (iOS 17–25):** `.regularMaterial`, a half-point hairline, and a soft shadow (`black 12%, radius 8, y 2`).
- **Banners over the map:** `floatingPanel()`, standard material on every version. A banner is content, not a control, so it never gets glass.

### Named Rules
**The Glass Is For Controls Rule.** Glass goes on things you tap over the map. Never on cards, sheets or banners.

## Shapes

- All corners are `.continuous` (squircle), like iOS.
- **Badge** 8pt: route badges and small tags.
- **Control** 10pt: buttons and fields inside a card.
- **Card** 16pt: cards and grouped blocks.
- **Capsule:** every floating map control and the search bar.
- **Circle:** bus markers and stop markers.

## Components

### Map controls
*Character: quiet glass, always 44pt high.*
- **Shape:** capsule, minimum height 44pt (Apple's minimum tap target).
- **Style:** `floatingControl(in: Capsule())`. Text in `.secondary` or `.primary`; icon in a status color only when it carries status.
- **Top row:** leading, what is going on: alerts, then the hidden-routes chip. Trailing, the map tools: my location (a 44pt glass circle, `location` in Signal Blue; `location.slash` in `.secondary` before permission). Every control is `.fixedSize()` and 44pt high.
- **Compass:** Link's own, in the same glass circle, under the location button. It shows only while the map is turned more than 2° from north, points north ("N" with a red pointer, like Apple's compass), and turns the map back to north on tap. It hangs as an overlay, so it never pushes anything down. `MapCompassButton`, fed by `MapHeadingModel` so a turning map redraws only the compass.
- **Bus over stop:** a tap on a bus wins over a stop under it. SwiftUI's Map draws stops above buses and has no z-order, so the stop marker passes its tap point to the map, and the map opens the nearest bus within 22pt of that point (`busUnderStopTap`, through `MapReader`). With no bus there, the stop opens.
- **Removed on purpose:** MapKit's scale bar (riders read stops, not miles), the system location button and compass (they did not match the glass controls), and the "updated 3s ago" pill (a ticking clock is noise while data is live; the status notice speaks when it is not).

### Status notice (map)
- One notice under the top row, the most important first: no internet, then "Can't reach live bus data", then "Live data paused · updated N min ago". Never two at once.
- `floatingPanel()`, primary text, the icon in red (no data) or orange (paused). It replaces the old red and yellow gradient capsules. `MapStatusNotice`.

### Favorite route chips (map)
- In the top control row, after the hidden-routes chip, only when the rider has favorite routes. The row scrolls sideways and clips before the location button. "All", then one chip per favorite route; a tap shows only that route.
- **Unselected:** glass capsule, route number in the primary color with a dot in the route color, so dark route colors (navy, maroon) stay readable on a dark map. **Selected:** filled with the route color, text white or black by contrast (`Color.readableText(onHex:)`), like the route badge; the dot stays and takes the text color, so the chip keeps its width. The fill fades in over 0.2s and nothing moves. A route with no buses now is dimmed. 36pt visual height, 44pt tap target.

### Service alerts
*Character: news only when there is news.*
- **Where:** the first row of the Routes tab ("Service Alerts", the top alert's icon in its status color, and the count; "None" with a quiet `checkmark.circle`). There is no alerts control on the map: riders rarely opened it. The banner still announces new alerts on the map, and a tap opens the sheet.
- **Banner (map):** only when there are active alerts, at most once per launch, and again only for a new alert or on a new day. It leads with the most severe alert (headline, up to two lines) and names its bus system and how many more there are. It uses `floatingPanel()`, hides after 8 seconds (never while VoiceOver runs), and has a 44pt ✕. Swipe up also dismisses it.
- **Severity:** many feeds leave it unset, so it comes from the GTFS effect. No service is Severe; detours, delays, reduced service and moved stops are Warning; the rest is Info (neutral, no hue). The row word is the effect in plain words ("Detour", "No Service"), not "Alert". Code: `Alert.level`, `Alert.kindText`.
- **Sheet:** a system `List`, one section per bus system (IU Campus Bus first), most severe first. Row: icon, kind word (Footnote, status color), headline (Body), and when it applies (Footnote). A row opens the full alert: kind, headline (Title 3), bus system, when, the agency's text, and its link. The sheet background is solid `Color.canvas`, not glass.
- **Times** in plain words: "Until May 8 at 11:55 PM", "Starts …", "Until further notice". No time line when the feed gives no dates.

### Onboarding
One welcome screen, one tap. It names what Link is (IU Campus Bus and Bloomington Transit, live in one app), lists three things it does as Apple-style feature rows, and tells the rider the location prompt comes next. Continue opens the map, and iOS shows its location prompt over it. Notifications are asked for later, when the rider saves their first alert. No Skip, Back or page dots: there is nothing to skip. Bus data loads behind this screen, so the map is ready when it opens. At accessibility text sizes the art is hidden and the text scrolls above a pinned Continue.

The map opens on IU's campus core, not the whole county. It moves to the rider only when they are within 25 km of campus.

### Stop details sheet
*Character: the answer first. A student opens it to learn "when is my bus?", so arrivals start right under the stop.*
- **Order:** toolbar (heart and bell leading; Directions and ✕ trailing; heart, bell and ✕ in the primary color, the heart turns pink and the bell blue when set), then the stop name (Title 2 bold) with its bus systems (Subheadline, secondary), then the route chips, then "Arrivals Today", then the Full Schedule row. Nothing sits between the chips and the arrivals.
- **Directions:** a labeled "Directions" capsule in the top bar, before ✕ (`figure.walk` + the word, semibold, `.borderedProminent` in Signal Blue). The word is the point: an icon-only walking figure was not clear. It is the one filled control in the sheet, and the only way to leave the app from it. Use an `HStack` of Image + Text, not a `Label`: an iOS 26 toolbar drops a Label's title. With the Directions setting on Ask, a tap shows the map-app choice first.
- **Route chips:** compact badges that filter the arrivals. At a stop both systems serve, one row per system with a short label ("BT", "IU"). 8pt between chips, 12pt between lines. A picked chip gets a ring; the others fade. "Show All" in the arrivals header clears the pick.
- **Arrival row:** badge in a scaled 36pt column (wide enough for "4S", so destinations line up), destination (Body semibold, the same name as the bus sheet header: "To Transit Center", never "Inbound" or "Outbound"), then "BT · Bus 2595" (Footnote, secondary). A loop (it ends where it starts, like every IU route) has no destination, so the title is the bus ("Bus 679") and the line under it names the route ("IU · W Route"). A scheduled loop with no bus yet says "W Route" over "IU". Trailing: the countdown ("4 min", `Font.countdownSmall`, tabular digits) above the clock time (Footnote, secondary). The countdown is the hero, not the clock time. A live prediction has `dot.radiowaves.up.forward` in `Color.statusLive` before the countdown; a scheduled time has no mark. VoiceOver says "live" or "scheduled".
- **No end-of-trip rows:** a bus that ends its trip at this stop is not listed. A rider can't board it, and the same bus shows again as the next trip that leaves here. Before this, Route 11's end stops listed one bus as both "Towards Campus" and "Leaving Campus". The Full Schedule follows the same rule (`StopTimesService.isTripEnd`).
- **One row per bus:** IU publishes detour copies of routes (WD "W Route Detour", FD "F Route Detour") with the same trips and times as the regular route, but only one of them runs. A detour trip and its twin due at the same scheduled time are one row: the live one wins, else the regular route (`StopTimesService.mergingDetourTwins`). The kept row shows as the regular route. The stop's chips, the search results and the Full Schedule show only W too: WD's times fold into the W card, and a time both have shows once (`droppingDetourTwins`, `foldingDetourTwins`). A detour route with no regular twin at a stop still shows on its own. App-wide, riders never see the copies as routes: the Routes tab, the route filter, Service Hours and the favorite chips list `DataSyncService.listedRoutes`. A detour bus shows and hides with its regular route's switch and heart (`addingDetourTwins`), and a running detour bus counts as its regular route running.
- **Header note:** "Schedule only" shows only when the stop has no live feed. With a live feed the marks on each row say it, so the header stays quiet.
- **Accessibility sizes:** the countdown and clock time move under the destination, so no word breaks mid-word.
- **Full Schedule:** a card row with a chevron under the list. It opens Today's Schedule: route chips in the same style as the sheet, one card per direction, times in a grid whose cell width scales with Dynamic Type. Past times are secondary; the next one is tinted in the route color. The page opens scrolled to the next departure.
- Rows sit on one `cardSurface()` with plain system dividers, inset to the text.

### Bus sheet
*Character: the stop sheet's twin. It answers "where is this bus going, and when does it reach my stop?"*
- **Header:** the route badge, then the destination (Title 2 bold) and "IU Campus Bus · Bus 667" (Subheadline, secondary). Both feeds send "Inbound" or "Outbound" as the headsign, so the destination is the trip's last stop: "To Transit Center". A loop (it ends where it starts) has no destination: the title is the bus ("Bus 674") and the line under it is "IU Campus Bus · E Route". A real headsign ("Towards Campus") is kept. One rule for every screen: `StopTimesService.destination(forTripId:)`, with the merged stop names.
- **Next stop card:** "Next Stop" or "At Stop" (route-colored icon, secondary text), the delay on the trailing side ("2 min late" in `statusWarning` from 2 minutes), the stop name (Title 3 semibold), the countdown (`Font.countdown`, live mark when live) with the clock time trailing, and a progress bar with "8 more stops on this trip". At the stop there is no countdown: "At Stop" is the answer.
- **Next Stops:** a timeline in the route color, five stops, then "Show All N Stops" as the card's last row. Each row: the stop name (Body) and the countdown and clock time, the same as a stop sheet row. The line fills the row, so it joins the next dot at any text size.
- **Times:** the "Due" rule from the stop sheet. A live time that goes back in the trip is dropped and the stop takes the delay of the stop before it (GTFS-Realtime delay propagation). This stops a loop's last stop from showing the trip's start time.
- **Accessibility sizes:** the header, the label row, and each row stack.
- **Toolbar:** the route heart (leading) and Close (trailing), both in the primary color, as on the stop sheet.

### Notifications tab
*Character: a system `List`, like Settings. One row per stop alert.*
- **Settings section (no header):** an "Arrival Notifications" switch (`bell` / `bell.slash`) that pauses every alert without deleting it, and a "Default Lead Time" menu picker (`timer`, 1 to 30 minutes). If iOS Settings blocks notifications, a "Turn On in iOS Settings" row with a warning icon shows. The footer says what the switch does in the current permission state.
- **Stops section:** each row is the stop name (Body semibold), its route badges (compact, in route-number order, wrapping), and "5 minutes before each bus" (Footnote, `secondaryLabel`), with a chevron. Rows dim to 50% while alerts are paused, and the footer says why.
- **Actions:** tap edits. Swipe right for Show on Map, swipe left or Edit to delete. A long press gives Edit Alert, Show on Map, Delete Alert.
- **Empty state:** `ContentUnavailableView` "No Arrival Alerts" that says where alerts come from: the bell on a stop.
- Text in a row Button uses label colors (`secondaryLabel`, `tertiaryLabel`), not `.secondary`, which takes the tint and turns blue.

### Arrival alert sheet
*Character: a system `Form` with Cancel and Save. It answers "when will my phone buzz?" before the rider saves.*
- **Opened from** the bell on a stop sheet ("New Arrival Alert") or a row in the Notifications tab ("Arrival Alert").
- **Order:** the stop name with one line on what an alert does; "Notify Me" picker ("5 minutes before"); Routes (badge in a scaled 36pt column, route name, a checkmark; header button Select All / Select None; IU routes first); Next Alerts; Delete Alert when editing.
- **Next Alerts:** the next three alerts still ahead: badge, destination, "Bus at 8:46 PM", and trailing `bell` + the alert time (Subheadline semibold, tabular digits). At accessibility sizes the alert time moves under the bus. The footer says live data can move the times.
- **Save** is disabled until a route is picked. The first save asks iOS for permission. If iOS says no, an alert offers Open Settings.
- Delete asks once in a confirmation dialog.

### Hidden-routes chip (map)
- Appears only while routes are hidden. Plain words, not codes: "IU Campus Bus" (only that system shown), "3 routes", "Favorites", "No routes". The title opens the Routes tab; the ✕ shows every route again in one tap. Counted with the same rule as the Routes tab (`MapViewModel.shownRouteCount`).
- There is no filter button on the map. Choosing routes lives in its own tab.
- When the shown routes have no buses but other routes do, the map shows Apple's `ContentUnavailableView` on a floating panel. Every route hidden: "All Routes Hidden". Some shown but not running: "No Buses Shown". The main button is Show All Routes (the one-tap fix); Choose Routes opens the Routes tab.

### Routes tab
*Character: a Settings-style page. Platform controls only.*
- **Service:** the first section. Service Alerts (with the count) and Service Hours, each opening its sheet.
- **Show on Map:** one switch per bus system, with a Settings-style icon (`graduationcap.fill` on IU Crimson for IU Campus Bus, `bus.fill` on BT Green for Bloomington Transit), and a Favorites Only switch (`heart.fill` on pink). A system switch is on while any of its routes shows; a footnote says "4 of 9 routes" when only some show.
- **Route sections:** one per bus system, IU Campus Bus first (most riders are students). Row: a check circle (shown on the map), the route badge in a fixed 50pt scaled column, the route name (Body), "Not running now" (Footnote) only when that is true, and a heart button (44pt). Check and heart are separate buttons. No bus counts.
- **Order:** favorites, then running routes, then the rest. The order is fixed when the page opens, so a tap never moves a row.
- **Toolbar:** one Show All / Hide All button.
- **Favorites Only:** only favorites show on the map; other rows dim and only their heart works. The switch is saved between launches.
- **Accessibility sizes:** the route name moves under the badge and wraps in full, so no name is cut off.

### Favorites tab
*Character: a system `List`. It answers "when is my next bus?" without the map.*
- **Stops first** (by name): the stop name (Body semibold, the merged name, as in search) and its next three buses: badge, `dot.radiowaves.up.forward` in Live Green when live, and "Due" or "N min" (Subheadline semibold, tabular digits, same rule as the stop sheet). The chips wrap at large text. Refreshes every 30 seconds. A tap opens the stop on the map.
- **Routes:** IU Campus Bus first, then by route number. Badge in the 50pt scaled column, the route name, and "Not running now" only when that is true. Footer: favorite routes come first in the Routes tab and as chips on the map.
- **Remove:** swipe, Edit, or long press. No Delete All: one wrong tap should never clear a list a rider built over weeks.
- **Empty:** `ContentUnavailableView` that says where the hearts are.

### Settings tab
*Character: a system `Form`, like iOS Settings.*
- **Sections:** preferences with no header (Appearance and Directions pickers in the menu style), Permissions (Location, Notifications), and About (Privacy Policy, Rate Link, View App Guide, Version). The independence disclaimer is the About footer.
- **Rows:** a `Label` with an outline SF Symbol in Signal Blue, text in the primary color. A row the rider taps is a Button, but its text stays primary; only the icon carries the tint (`RowLabel`).
- **Permission state** is one word on the trailing side: "On", "Off" or "Turn On". The tap asks for permission if the rider has not chosen yet; otherwise it opens iOS Settings.
- At accessibility text sizes, the system moves each value under its label. Never fight this with `fixedSize` or a line limit.

### Search bar
- **Shape:** a short capsule pill, `floatingControl`, centered above the tab bar. It hugs its content ("Search"), so it hides little of the map. A pinned place shows its name (cut with "…" at 260pt scaled) and a ✕.
- **Text:** "Search" in the primary color, Body medium, capped at `accessibility2`. The search sheet's field keeps the full placeholder, "Search stops and places".
- **Search sheet:** one capsule field at the top with a clear button inside it, and no other close button. A swipe down closes the sheet.
- **Stop results:** pin icon in a scaled 28pt column, the stop name (Body), then one wrapping line of the bus systems ("BT · IU", Caption medium) and every route badge, IU first, then by route number. Never cut the list short: at a busy stop like Neal Marshall the badges wrap onto a second line.

### Service hours sheet
*Character: a system `List`. It answers "does my bus run today, and until when?"*
- **Opened from** the Service Hours row at the end of the Routes tab.
- **Day picker:** a segmented control (Weekdays, Saturday, Sunday) that opens on today's day type. Its footer: first and last bus of the day; holidays and IU breaks can change service.
- **Sections:** one per bus system, IU Campus Bus first. Row: route badge in a scaled 50pt column (fits "Shtle"), route name (Body), and the hours ("7:25 AM – 10:00 PM", Subheadline semibold, tabular digits, in the rider's time format). A day with no buses says "No service" in `secondaryLabel`.
- **Week detail:** a tap pushes one row per weekday (`LabeledContent`), Monday first. Today's name is semibold.

### Route badge
*Character: the bus sign.*
- **Fill:** the route color. **Text:** white or the route's text color, `Font.routeNumber`.
- **Shape:** 8pt continuous corners. Padding 10 × 6 (regular) or 8 × 4 (compact). No minimum width, so gaps between badges stay even.

### Cards / Containers
- **Background:** `cardSurface()`, `Color.surface`, 16pt corners.
- **Padding:** 20pt (`Space.xl`) for content cards, 16pt for dense rows.
- **Nesting:** do not put a filled row inside a filled card. Use dividers inside a card, or use a system `List`.

### Navigation
- **Tab bar:** the system `TabView` with SF Symbols: Map `map`, Routes `point.topleft.down.to.point.bottomright.curvepath` (a path between two stops), Favorites `heart`, Notifications `bell` (no badge: a badge means something new to read, and saved alerts are not that), Settings `gearshape`. Liquid Glass on iOS 26, the standard bar before it.

## Do's and Don'ts

**Do**
- Use system text styles, system colors and SF Symbols everywhere.
- Let route colors carry identity. Keep everything else neutral.
- Test every screen in light, dark, and at the `accessibility-large` text size.
- Use the system `List`, `Form`, `TabView`, `Menu` and sheet detents before building a custom version.
- Give every icon-only button an accessibility label.

**Don't**
- Don't use `.system(size:)` for text, and don't hard-code hex colors in views. Add a token instead.
- Don't use Signal Blue for decoration, or red for anything that is not severe or destructive.
- Don't put glass on cards, sheets or banners.
- Don't nest a filled card inside a filled card.
- Don't show a status code like "18/18". Say it in words, and only when it is not the default.
- Don't add bottom padding to make room for the tab bar. The system tab bar sets the safe area.
- Don't use IU or Bloomington Transit logos or the IU trident. Link is independent. IU Crimson and BT Green appear only on the two bus-system icons.
- Don't add actions as tabs. A tab is a place.
