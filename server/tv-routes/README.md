# Qiliu trusted TV route catalog (v1)
Serve `routes.json` over HTTPS with `Content-Type: application/json`; the
included exact nginx location serves the catalog alone, not live media.
Set `QILIU_TV_CATALOG_URL` at iOS build time to the trusted operator's
catalog URL. Users can override or disable it via Manage Custom TV Channels.

Each route is an **officially published or independently authorized**
candidate, not a guarantee of availability. Use the exact channel ID,
stable route ID, attribution, and the published HTTPS .m3u8 URL without
credentials. Do not expose relay addresses, access tokens, private feeds,
or links of unclear authorization. The two seed entries are attributed
by the broadcasters in their published player data:
- RTHK TV33: https://programme.rthk.hk/channel/radio/player_live_txt.php
- TDM CCTV1 71: https://www.tdm.com.mo/zh-hans/live?ssr=on

At installation neither alternative was usable on the user's Japanese
network (403 or timeout respectively). The app excludes them from its
playable plan unless the bounded manifest inspection succeeds; even that
does not prove the picture is correct. The app rotates distinct providers
and ranks locally observed picture/failure evidence for 30 minutes. It
caches good catalogs for 15 minutes, with an outage fallback of up to
24 hours. Explicit user selection takes precedence. Unknown catalog schema,
invalid URLs, duplicate routes and cross-channel aliases are rejected.
No program media, access keys or licenses are served by this catalog.

To publish a verified change, validate the JSON/schema first and install
a new routes.json with an atomic file rename. No app build or nginx reload
is needed for catalog updates. Keep the previous file for rollback.
