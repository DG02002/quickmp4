# Finder and the menu bar

```sh
quickmp4 --install-finder
```

Right-click videos or folders in Finder and choose **Quick Actions › QuickMP4**. Progress appears in the menu bar. Files you add later join the same queue.

If `quickmp4 --doctor` says an older Quick Action is installed, run the command again.

> [!WARNING]
> `quickmp4 --uninstall-finder` removes the action, and also QuickMP4's settings and logs.

<details>
<summary>Add or remove it by hand</summary>

To add it:

1. Open Automator and create a new **Quick Action**.
2. Set "Workflow receives current" to **files or folders** in **Finder**.
3. Add **Run Shell Script**. Set "Shell" to `/bin/zsh` and "Pass input" to **as arguments**.
4. Replace the script with this, and save it as `QuickMP4`:

   ```sh
   /opt/homebrew/bin/quickmp4 --finder "$@" </dev/null >/dev/null 2>&1 &!
   ```

To remove it, choose **Close** in the menu bar, then move these to the Trash:

- `~/Library/Services/QuickMP4.workflow`
- `~/Library/Application Support/QuickMP4`
- `~/Library/Logs/QuickMP4`

</details>
