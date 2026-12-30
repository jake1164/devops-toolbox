# Workstation shortcuts via Infisical

The image carries a read-only copy of the installer. The workstation runs it
with the local Infisical login. No credential moves into the toolbox.
Use Python 3.9+, Infisical CLI with SSH command execution and JSON account
listing (target CLI 0.46.4), and PowerShell 7 or Zsh. Run from an ordinary
workstation terminal. Use a trusted checkout of the release to confirm the
SHA-256 below. Never take the expected hash from the serving toolbox.

Replace the sample account with your development PAM path. Append more
trusted development paths as separate arguments for ordered fallback.
Use a toolbox running this release for the first path during installation.
Review your profile for shortcut conflicts first. The supported convention
is a single alphanumeric site prefix followed by a name like lab-app-srv1
or lab-app-srv1-dev. The site prefix is stripped. Only include trusted PAM
organizations in your local CLI context.

## First installation and changes of trust

Run the install command interactively. The first development path must have
a corresponding administrative SSH entry in the same folder (remove the
trailing `-dev`). The installer verifies that the CLI reports `requireMfa: true`
for that entry and runs only `true` through a five-minute administrative PAM
session. Approve the expected passkey prompt. No sudo or Docker access is
needed. A missing policy, cancellation or command failure prevents profile
installation. The installer bytes come from the development account and
are verified before execution. No MFA response is stored in the profile.

A new installer digest or missing managed block requires authorization again.
Routine refresh with the installed digest only uses development access.
The local marker is a convenience, not proof of identity. Someone able to
edit the profile can also define shortcuts manually. Each connection still
requires Infisical authorization. Keep administrative MFA enabled and
give automation identities access only to the intended development accounts.
Do not approve unexpected prompts.

## Windows PowerShell

```powershell
py -3 -I -B -c 'import sys,hashlib,subprocess; p=sys.argv[1]; b=subprocess.check_output(["infisical","pam","access",sys.argv[3],"--duration","5m","--","cat","/usr/local/share/devops-toolbox/pam-sync.py"],timeout=45); hashlib.sha256(b).hexdigest()==p or sys.exit("Wrong installer digest"); exec(b)' 1fcf017959688c9f62eac737b814c7143f4432d5024a338a6fbdba96afd5031b "$PROFILE" servers/lab-app-srv1-dev
```

## macOS Zsh

```zsh
python3 -I -B -c 'import sys,hashlib,subprocess; p=sys.argv[1]; b=subprocess.check_output(["infisical","pam","access",sys.argv[3],"--duration","5m","--","cat","/usr/local/share/devops-toolbox/pam-sync.py"],timeout=45); hashlib.sha256(b).hexdigest()==p or sys.exit("Wrong installer digest"); exec(b)' 1fcf017959688c9f62eac737b814c7143f4432d5024a338a6fbdba96afd5031b "$HOME/.zshrc" servers/lab-app-srv1-dev
```

## Everyday use

Open a new terminal after installing or syncing. Run `pam-sync` when your
inventory changes. Existing shortcuts work independently of the installer.
The wrapper tries configured sources in order, skipping failures and digest
mismatches. It checks the complete output in memory before execution.
A changed installer requires rerunning the installation command with the new
reviewed digest, even for an upgrade. Image-only changes need no reinstall.
Pinning verifies exact bytes, without a signing service or an automatic trust update.

`app-srv1` requests 8h and `app-srv1-dev` requests 12h. Set environment
variables `PAM_ADMIN_DURATION` and `PAM_DEV_DURATION` outside the managed
block to customize these. Use `app-srv1-dev 30m` for one connection.
PAM enforces actual permissions, MFA and maximum durations. These commands
do not modify PAM templates. Keep administrative sessions separate from agents.

The first installation backs up an existing profile beside it. Sync replaces
the marked block, including shortcuts removed from the inventory. Simple
single-command functions matching the same name and PAM path migrate
automatically. Duplicate names, common custom function conflicts, malformed
inventory and missing configured development access stop the update.
Inspect other sourced profiles for aliases or overrides. If your profile
syncs across machines, let the change propagate before editing elsewhere.
To uninstall, remove the marked block and open a new terminal. Restore any
desired legacy functions from the backup. No scheduled task or Python file
is installed on the workstation.

## Upgrading to 0.3.1

Update the serving toolbox to v0.3.1 first. Run the installation command
above with your own development path, including on already configured
workstations. The new digest requires MFA once. Open a new terminal and
run `pam-sync`. A failed 0.3.0 migration needs no manual cleanup.

Zsh migration recognizes `function app-srv1 {`, `function app-srv1() {`
and `app-srv1 () {` with the original single access command. Extra commands
or different account paths still stop migration for review.
