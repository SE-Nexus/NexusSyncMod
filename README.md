# NexusSyncMod

[![Workshop](https://github.com/SE-Nexus/NexusSyncMod/actions/workflows/workshop.yml/badge.svg?branch=main)](https://github.com/SE-Nexus/NexusSyncMod/actions/workflows/workshop.yml)

Steam mod for client side components of Nexus

https://steamcommunity.com/sharedfiles/filedetails/?id=3322895374

Workshop updates are built and published by [GitHub Actions](.github/workflows/workshop.yml). See [Publishing to the Steam Workshop](#publishing-to-the-steam-workshop).

## Publishing to the Steam Workshop

[.github/workflows/workshop.yml](.github/workflows/workshop.yml) runs on the self-hosted Windows runner that also builds NexusGlobal. It compiles the mod against that runner's dedicated server (`C:\ci\torch`, installed by the NexusGlobal workflow), so run that workflow there at least once first.

- **Every push to `main`:** compiles the mod scripts and stages the Workshop files, the same set `build.bat` copies (`Data`, `Models`, `Textures`, `Audio`, `metadata.mod`).
- **To publish:** go to **Actions → Workshop → Run workflow** on `main` and tick **publish**. It uploads only if the mod files changed since the last upload; tick **force** to upload anyway. The change note is the commit list since the last upload, unless you type one.

Each upload is tagged `workshop/<date>-<run>`. Title, description, preview image, tags and visibility are not changed by the workflow; edit those on the Workshop page. The item id is read from `NexusSyncMod/modinfo.sbmi`.

### Steam login

Add an environment named `workshop` (**Settings → Environments**), restricted to the `main` branch, with these secrets:

| Secret | Value |
| --- | --- |
| `STEAM_USERNAME` | Steam account that owns the Workshop item |
| `STEAM_PASSWORD` | Optional, see below |
| `STEAM_SHARED_SECRET` | Optional: the Steam Guard `shared_secret` (base64), so the workflow can generate login codes |

Steam Guard asks for a code on a new login. There are two ways to handle it:

1. **Saved login (recommended).** On the runner, run `C:\ci\steamcmd-workshop\steamcmd.exe +login <username>` once, then enter your password and Steam Guard code. SteamCMD keeps a login token in that folder, and the workflow logs in with only `STEAM_USERNAME`. Leave `STEAM_PASSWORD` unset. When the token expires, the run fails with a Steam Guard message; log in by hand again.
2. **Password and shared secret.** Set `STEAM_PASSWORD` and `STEAM_SHARED_SECRET`. This only works if you have the `shared_secret` from your authenticator.

### Discord

To post uploads and failures to Discord, set the repository secret `DISCORD_WEBHOOK_URL`. Optionally, also set the variables `NOTIFY_BUILDS` (`true` posts passing checks too), `DISCORD_USERNAME` and `DISCORD_AVATAR_URL`. These are the same settings the NexusGlobal workflow uses.

## License

NexusSyncMod is **source-available, not open source**. It's under the [PolyForm Noncommercial License 1.0.0](LICENSE). The [EULA](EULA.md) explains it in plain language:

- Free for personal and community use, including servers that take donations.
- You may modify it and share noncommercial forks under a different name, marked unofficial and linking back here.
- Selling it, or charging for access to its features, needs permission.

**Please contribute to this repository** instead of keeping changes in a fork. See [CONTRIBUTING.md](CONTRIBUTING.md).

Not affiliated with or endorsed by Keen Software House. Space Engineers is a trademark of Keen Software House.
