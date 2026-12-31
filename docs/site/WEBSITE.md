# The website

Plain pages in `website/`, no build. They are meant for **GitHub Pages**, which is free for public repositories and not allowed for online shops, so it fits a project that sells nothing:
`https://monderichi.github.io/possum-ipad-ground-control/`.

| Page | Content |
|---|---|
| `index.html` | what the app is, how to get it |
| `install.html` | how to install, the same steps as `INSTALL.md`: change both together |
| `support.html` | help, connecting, where to ask |
| `safety.html` | the points of the notice in the app (`SafetyNoticeView`): change both together |
| `privacy.html` | privacy policy, linked from the app |
| `terms.html` | licence and liability, linked from the app |
| `credits.html` | data sources, licences, names |

- The app links to `/privacy`, `/terms` and `/support`. Installed copies keep these addresses, so never change them once the app is public.
- Links between the pages are relative, so the site also works in a subfolder and from a local file.
- `python3 scripts/check_website.py` finds dead links and texts that differ from the app. Run it after each change.
- The project is free and has no seller, so there is no legal notice with an address. If anybody ever takes money for the app, look at this again.

**Publish:** *Settings > Pages > Source: GitHub Actions*, then *Actions > Website > Run workflow* (`.github/workflows/website.yml`).

**No name, address, e-mail or tax number belongs on this site**, and no picture whose origin is not known.
