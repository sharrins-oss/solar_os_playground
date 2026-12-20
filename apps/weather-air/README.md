# Weather and Air Quality

Weather and air quality for e-paper, in portrait or landscape, by touch or
keyboard. It is a companion to the Python Weather app: the same Open-Meteo data,
but with air quality and no setup step.

What it shows:

- Current temperature (large), conditions, feels-like, high and low, humidity,
  wind, rain chance and UV.
- The next eight hours (six in landscape): temperature, a rain bar and the rain
  chance for each hour.
- Air quality: an AQI band with a plain-English line ("clean", "fine", "go easy",
  "limit", "stay in"), plus PM2.5, PM10, NO2 and ozone.
- Indoor temperature and humidity from the board's own sensor, when it has one.

Launch with `playground run weather-air`. The app needs a graphics display, Wi-Fi
and a touchscreen or keyboard. With neither a touchscreen nor a keyboard it says
so and exits.

## Controls

- Touch: tap REFRESH to fetch again and QUIT to leave. Swiping in from the left
  edge also leaves.
- Keyboard: R refreshes, Q or Esc leaves, and N flips the page on a small
  screen (see Display). When a keyboard is attached the buttons show their
  letters, if they fit. Q also works while a fetch is in progress.
- The app leaves by itself after three minutes without a tap or key.

## Display

The screen is laid out for 400x240 (landscape) or 240x400 (portrait) and scaled
to fit whatever canvas the board reports, centred on both axes. It redraws when
the screen rotates.

Text uses one fixed size, so on a canvas smaller than that layout (320x240,
240x320, 480x222, 384x168) the app switches to two pages instead of shrinking:
page 1 shows the current weather and the next hours, page 2 shows air quality
and indoor readings. The NEXT/BACK button or the N key flips between them. On
wide, short screens the hours become a list with a rain bar for each. The page
counter (1/2) sits in the top corner, and fetch progress or an offline notice
replaces "as of" in the header line.

## Location, battery and files

There is no GPS, so the app asks an IP geolocation service (ipwho.is, falling
back to ipapi.co) where you are. That is city level at best, and on a phone
hotspot it can be the carrier's gateway city. The last good location is saved,
and London is the fallback if a lookup has never worked. To pin a place, edit
`LAT`, `LON` and `PLACE` at the top of `weather.lua`.

Wi-Fi is switched on only for the fetch and switched off again on exit if the
app turned it on. It never polls in the background.

Files written: `/weather/loc.txt` (last location) and `/weather/cache.txt`
(last data, shown while it refreshes).

## Testing

Touch use of the full layout was tested on a Seeed reTerminal Sticky
(3.97 inch e-paper) running SolarOS 4.19.1. The keyboard controls, the scaling
on other canvas sizes, the two-page layout for small screens and the rounded
temperature digits have only been checked against a mock, not on a device. In
particular the two-page layout has not been seen on a real 320x240, 480x222 or
384x168 display, so expect rough edges there.
