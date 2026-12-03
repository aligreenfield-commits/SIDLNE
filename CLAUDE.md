# SIDLNE: notes for working on this repo

## App Store releases: about one a month

- Bundle app changes into one App Store update a month instead of submitting after every change. The public Version History stays steady and families get fewer update notifications.
- Merging to main still builds a TestFlight build (ios.yml); that's fine. Only *submitting* (appstore.yml with "submit") waits for the monthly release.
- Submit sooner only for a real bug or crash fix, or when the owner asks for a release.
- Website-only changes (sidlne.app pages, links, sponsors.json) never need an App Store update.
- Old TestFlight builds are expired on the 1st of each month by testflight-cleanup.yml.

## "What's New" notes (appstore/listing.json `whatsNew`)

- 2 to 4 short lines, friendly, written for parents. Lead with the best feature.
- Say what it does for the family, not how it's built. No jargon, no emoji.
- Example:
  ```
  Your whole family schedule, now on your Skylight, Google or Apple Calendar.
  See every game in the week or month at a glance.
  Schedule changes now show up as one quiet line. Tap it to see what moved.
  ```
