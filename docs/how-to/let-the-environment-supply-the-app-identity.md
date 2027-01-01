# Let the environment supply the App's identity

`/development:open-pr` opens pull requests as the Claude Maintenance App, so
that you can approve them. To do that it creates a short-lived token from the
App's private key, which it reads from your Mac's Keychain.

On a sandboxed development machine that key must not be present. A proxy
outside the sandbox can hold it instead and add the App's token to the GitHub
API calls that open or change a pull request. Set one environment variable to
tell the skills that your environment works this way. Setting up the proxy
itself is not covered here.

## Turn it on

Add the variable to your settings on the sandboxed machine:

```json title="~/.claude/settings.json"
{
  "env": {
    "claude_app_identity": "environment"
  }
}
```

If it does not appear to take effect, restart the session: the tools a session
runs inherit their environment from the running Claude Code process.

## Turn it off

Remove the key, or set it to `""`.

| Value | What happens |
| ----- | ------------ |
| unset, `""` | the skills create the App's token themselves (the default) |
| `environment` (any case) | **the environment supplies the App's identity** |
| anything else | as if unset, with a warning that names the value |

## What changes when it is on

- **No key is read.** `/development:open-pr` creates no token and looks in
  neither the Keychain nor `apps.json`.
- **You push.** The branch goes to `origin` with your own git credentials. The
  checkpoint pushes of `/development:resolve-issue` do the same.
- **Plain `gh` opens the pull request** and arms auto-merge. The skills set no
  `GH_TOKEN`, so the identity is the one your environment supplies.
- **The author is checked first.** If the pull request turns out to be authored
  by you instead of an App, the skill says so and does not arm auto-merge. Check
  the proxy, close the pull request and run the skill again.

Nightly maintenance, `/development:sync-prs` and the Claude Approver do not
follow this setting. They still need their keys.

## Check your branch rules

You are now the last person who pushed to the branch. If a branch rule requires
approval from someone other than the last pusher, your own approval does not
count and someone else has to approve. In GitHub's settings that rule is called
**Require approval of the most recent reviewable push**. Without it, you can
approve the pull request as before, because the App is its author.
