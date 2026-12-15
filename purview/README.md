# Private personal-care site bootstrap

> **Kit note:** the IDs, tenant name and site URL below are example
> placeholders (see `config/environment.template.json`); the site name
> `ZavaPersonalCareInternal` is a fictional example you can change in
> `Initialize-PersonalCareSite.ps1`. The dated notes are background from the
> original build. This script creates and locks down the pilot SharePoint site only. The
> sensitivity label, label policy and library defaults are **manual** steps in
> the Microsoft Purview portal - see the main [README](../README.md#after-import-manual-steps).


`Initialize-PersonalCareSite.ps1` runs only in **Windows PowerShell 5.1**
with `Microsoft.Online.SharePoint.PowerShell` 16.0.27814.12015 or later.
It targets only tenant `e0e0e0e0-0000-4000-8000-000000000001`, admin
`https://exampletenant-admin.sharepoint.com` and site
`https://exampletenant.sharepoint.com/sites/ZavaPersonalCareInternal`.

## Native progress (December 7, 2026)

The guarded `-Apply` created the site above. Native readback reported it Active,
non-group-connected and with external sharing `Disabled`. Provisioning stopped
at the conservative principal check **before** adding the pilot. Preserve the
existing gitignored receipt at stage `SiteCreated`; do not recreate or adopt the
site using another receipt. Its sharing field remains `NotVerified` because the
combined privacy gate did not complete.

Service/broad-looking entries in the site-user cache require effective-permission
review; they are not themselves proof of access. Conversely, group membership
alone does not exclude direct grants. Newly created default groups initially
reported generic names and later converged to the title-prefixed names expected
by the script. Do not change the expected names based on the transient snapshot.
The later supported SharePoint UI showed only the three default permission
groups, empty Members/Visitors groups and the setup administrator as a site
collection administrator. These are configuration observations, not a negative
access test. The pilot has not been granted site membership.

Separate, tenant-verified administrative UI work subsequently created all four
empty business libraries: **Product Information**, **Governance Records**,
**Commercial Confidential** and **People Data - Synthetic**. It also created
the approved file-only encrypted label **Zava Personal Care - Highly
Confidential** (`e0e0e0e0-0000-4000-8000-000000000038`) and publication policy
**Zava Personal Care - Restricted Pilot**
(`e0e0e0e0-0000-4000-8000-000000000039`). The label's configured recipients and
the policy's publication audience are exactly the approved administrator and
pilot. Independent Purview PowerShell readback verified the saved configuration;
the initial distribution status was `Pending`, not established client availability.

**Library defaults remain blocked:** the synthetic people-data library's modern
Library settings pane does not expose a sensitivity-label selector; advanced
settings did not expose one either. Its permissions inherit the parent site.
A tenant/audience-verified Graph read of the setup administrator's license
details found active SharePoint Enterprise and MIP CLP1/CLP2 service plans.
That observation does not establish the missing selector's cause or complete
commercial entitlement. No license or tenant setting was changed.

The guided walkthrough reconfirmed the missing modern control and found no IRM
link on the classic library settings page; the latter does not prove actual
library IRM state. A later explicitly approved URL-only reconnection failed with
`No valid OAuth 2.0 authentication session exists`, despite completion of the
sign-in prompt. No resource reads followed. The earlier successful connection
mode below is historical evidence, not a guarantee or current context proof.
The policy creation timestamp is December 7, 19:07:19 UTC; its stated up-to-24-hour
publication window reaches December 8, 19:07:19 UTC. Recheck publication then,
or earlier if sync completes; do not assume waiting resolves the missing control.

The new label's configured recipient rights omit `EXTRACT`; ordinary recipient
view/edit rights must not be presented as Copilot retrieval permission.
Creator/owner exceptions remain. No business content was uploaded, no library
default was applied and no native file/agent enforcement test was completed.
(The original test evidence for this is private and not included in this kit.)

## Connection and execution gates

In an already-connected console, independently verify that console's SPO
connection targets the required tenant **and** admin URL, then assert both:

```powershell
$verified = @{
    VerifiedConnectedTenantId = 'e0e0e0e0-0000-4000-8000-000000000001'
    VerifiedConnectedAdminUrl = 'https://exampletenant-admin.sharepoint.com'
}
.\purview\Initialize-PersonalCareSite.ps1 @verified
# Only after reviewing preflight, explicitly authorize provisioning:
.\purview\Initialize-PersonalCareSite.ps1 @verified -Apply
```

Assertions are operator attestations, **not inferred connection proof**.
There is no documented SPO context getter used here. If the connection cannot
be independently verified, use explicit `-Connect` instead of assertions.
This intentionally replaces this console's SPO connection using the fixed admin
URL using the documented default connection mode. This mode succeeded during
the December 7 native preflight; the explicit `ModernAuth`/`AuthenticationUrl`
combination failed with no valid OAuth session. No system-browser or localhost
callback mode is requested. Authentication may still fail under tenant/client
restrictions: there is no fallback, token extraction, Azure CLI token reuse,
app registration, consent or localhost listener.

The script anonymously checks the admin service's actual `WWW-Authenticate`
realm before resource operations (and again after explicit authentication).
This establishes the endpoint tenant, **not** the identity/context of a
separately connected SPO session. Redirects and mismatched/missing realms fail.

## Bounded changes and recovery

- Default preflight makes no SPO changes; it writes a sanitized local receipt.
- `-Apply` creates one non-group-connected `STS#3` site, title
  **Zava Personal Care - Internal**, owner
  `site.owner@exampletenant.onmicrosoft.com`, storage quota 1,024 MB.
- Immediately after synchronous creation, external sharing is set to `Disabled`.
  Exact URL, SiteId, title, owner, template, active status, non-group connection,
  sharing and a conservative site-user allowlist are checked before adding
  `pilot.user@exampletenant.onmicrosoft.com` to the exact Members group.
  Unexpected principals, pilot admin rights or nonstandard group permissions
  stop the grant. Membership and privacy are read back.
- The site-user snapshot is **not a comprehensive permissions/link audit**.
  An empty site and restricted membership are the intended initial boundary.
  Review complete effective permissions before uploading even synthetic fixtures.
- Existing sites without a matching captured SiteId receipt are never adopted.
  An exact bounded URL-filter lookup distinguishes absence; permission/service
  errors propagate and never authorize creation.
- Default receipt: `.local-data\personal-care-site.receipt.json`
  (gitignored). `-ReceiptPath` may select another `.json` file **inside this
  repository**; protect it from tampering and do not commit identity receipts.
  Symlinks/junctions are refused. Receipt updates are atomic and locally locked.
- Preserve the receipt after any failure. A `CreateRequested` stage without a
  SiteId requires **manual reconciliation**, whether the site is visible or not.
  No automatic create retry or rollback/delete is attempted. Do not erase/change
  the receipt path to bypass that hold. A bound site can resume with `-Apply`;
  identity changes stop it before modifications. Sharing failures never permit
  pilot membership. Pending action markers survive interruption.

## Script boundary and remaining native gates

The bootstrap itself does not configure content, libraries, site scripts/designs,
tenant policy, global settings, Purview labels, library defaults or encryption.
The separate UI changes above do not mean its stopped principal gate passed.
Preserve the receipt as script progress; do not rewrite it to claim those gates
completed or blindly rerun provisioning after out-of-band changes.

Remaining gates are publication availability, the missing library-default
control, the commercial data owner's exact protection/audience decision, bounded
pilot site access and native tests using nonempty synthetic documents. Public
file classification does not make the site public. Location defaults are not
content inspection or automatic backfill of existing files. Site privacy and
saved label configuration do not establish effective file/agent enforcement.

## Offline validation

```powershell
powershell.exe -NoProfile -NonInteractive -File .\purview\Test-InitializePersonalCareSite.ps1
```

The dependency-free fixtures use Windows PowerShell 5.1's parser and local
function mocks for **every** HTTP, authentication and SPO command, with module
autoloading disabled. No cloud requests or authentication occur. They cover
scope/realm guards, no-write default, explicit connection options, safe create
ordering, privacy/membership gates, receipt binding and uncertain-create holds.
