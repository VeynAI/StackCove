# StackCove desktop helpers

Mac and Windows share one offline workspace for choosing a paired iPhone and exporting its app icon index. The native shell owns the title bar, system save dialog and file reveal. All interface copy is Simplified Chinese. The package never loads remote fonts or images.

## Layout and tokens

A dark lagoon panel carries the existing CoveMark and StackCove wordmark. The system title bar identifies the desktop product. The paper surface holds one heading, one device selector, the current operation and its primary action. The device selector has no persistent connection-status subtitle. The rail collapses to a brand bar at 580 CSS pixels. Result counts use tabular figures. In src/app.css the ink, paper, line, lagoon and muted roles drive both themes; system appearance chooses the palette. System fonts provide Chinese glyph coverage.

## Controls and motion

Both platforms use the same shadcn button and native-select, BoardUI divider and class merge utility. Native select provides platform keyboard interaction. Only paired phones from the host can be selected. One operation runs at a time. Cancelling a save restores the previous view. Empty and error states retain refresh, and a completed export exposes the real saved file. Live status announces stages, while the progress element conveys actual counts.

The local Telegram motion lab's staggered appearance in Sources/MotionComponents/Motion.swift spaces items 40 ms apart. The three result counts use that interval and a 250 ms settling entrance with 3 px travel. BoardUI's 150 ms feedback is used for hover and progress. Reduced motion disables transforms, spins and delays. All counts appear immediately in the accessibility tree.

## Component provenance

The shadcn CLI installed button and native-select; imports target the shared merger and the individual Radix slot. BoardUI divider and cx come from the local integration's official free-component installation. Their MIT notices are in licenses. Vite generates licenses for bundled dependencies at build time.
