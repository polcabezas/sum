# How sum. moves

One rule: **nothing is replaced under the pointer without showing where the new thing came from, where the old one went,
and how to go back.** Every new screen and button follows it. The code is in `Sum/Views/Shared/Travel.swift`.

| You… | What happens | Use |
| --- | --- | --- |
| Open something from a card, ring or row | Mac and iPad: it grows out of what you clicked until it fills the page; going back shrinks it into the same place. iPhone: it slides up in a sheet | `ZoomButton` + `ZoomStage` (Mac, iPad); `.sheet` (iPhone) |
| Pick another page | It slides in from its side of the sidebar or tab bar | `PageTravel`, `TabArrival` |
| Step in time | The next stretch comes from the right, an earlier one from the left | `.arrives(key) { .forward / .back }` |
| Look closer or wider (a day of a week) | It zooms in or out | `.arrives(key) { .closer / .wider }` |
| Follow a button to a setting | Settings slides in, scrolls to the card and lights it up | `DashboardState.jumpToSettings(_:)`, `.arrivalGlow` |
| Do something with a result | A line of news drops in at the top of the page, wherever it's scrolled | `.floatingBanner()` |

- **One way back, always in the same place.** Between pages it's the arrow beside the sidebar's button (Mac and iPad; Esc does
  the same). On iPhone a sheet is swiped down, or put away with Done. Never a second one on the page itself. Inside a
  page, where that arrow doesn't reach, it's a named link: "‹ Week" (`BackLink`).
- **No empty moment.** New content starts part-visible, never from nothing: a blank frame reads as a flicker. Data the next
  page needs is read early (`MetricPreload`), and a page leaving keeps its content until it's gone.
- **Only the drawing moves**: offset, scale, clip and opacity, through `drawn(…)` in `Travel.swift`. Never a plain
  `scaleEffect` or `offset` around a page or a chart: they reach its layout, and a chart at a scale of 1.00003 never
  settles, which froze the iPad app.
- **Reduce Motion** turns all of it into short fades.
- An animation on a `Button`'s label goes inside the label: the button's style cancels one from outside on release.

On iPhone and iPad a page is exactly as wide as the screen (`fitsPageWidth()` on every scroll view's content) and shows no
scroll bars (`hidesTouchScrollBars()` in sheets).
