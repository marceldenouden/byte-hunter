# Installing at a customer site

The [README](../README.md#install) covers the simple case: IPM already available, a public
network, no corporate web server in front of IRIS. At a customer site one or more of those
are usually missing. This is the plan for that case: IPM from a local file, the package from
a local `.tgz`, LDAP, and a web server (IIS) in front of IRIS.

## 1. Install IPM

If `zpm` is not yet available, load it from the IPM installer XML (here `zpm-0.10.10.xml`,
use whatever version was provided):

```
%SYS>do $system.OBJ.Load("C:\temp\zpm-0.10.10.xml","ck")
```

This only registers `zpm` in the namespace it is loaded into. Map it to every namespace so it
is available wherever byte-hunter ends up:

```
%SYS>zpm "enable -map -globally"
```

Check with `zpm "version"` (0.9.0 or later is needed).

## 2. Load the byte-hunter package

In the target namespace (its own `BYTEHUNTER` namespace, or `USER`; see the README for why a
dedicated namespace is recommended):

```
BYTEHUNTER>zpm "load C:\temp\byte-hunter-0.13.1.tgz -v"
```

**Virus scanners can break this.** `zpm load` extracts the `.tgz` itself and reads the files
straight back; a scanner that locks or quarantines a file on creation can leave it empty by
the time IPM reads it. We have seen this hit the dashboard's `.js` files specifically
(`web/app.js`, and especially `web/vendor/echarts.min.js`, the largest file in the package).

- Before loading, add a temporary exclusion for the IRIS instance's manager directory (or at
  least its `Temp` and `csp` subfolders) in the virus scanner, and remove it again afterwards.
- **Verify afterwards** rather than assume it worked: open `<install>/csp/byte-hunter/app.js`
  and `.../vendor/echarts.min.js` on disk and check they are not 0 bytes, or just open
  `/byte-hunter/` in a browser on the IRIS server itself (bypassing any web server in front of
  it, see step 5) and check the dashboard actually renders instead of showing a blank page.
- If a file did come out empty, extract the `.tgz` with a normal archive tool (7-Zip, `tar`)
  and copy the missing file(s) from `web/` into `<install>/csp/byte-hunter/` by hand, matching
  the folder structure. This only needs doing once per load; loading the package again will
  overwrite it the same way if the scanner is still in the way.

## 3. Check the roles of the web applications

The package creates both web applications in the namespace it was loaded into. Check them in
**System Administration › Security › Applications › Web Applications**:

| Application | Authentication | Application roles |
|---|---|---|
| `/byte-hunter` | Unauthenticated | The role of the namespace's database: `%DB_USER` when installed in USER, `%DB_BYTEHUNTER` in a BYTEHUNTER namespace |
| `/api/byte-hunter` | Password (or LDAP, see step 4) | None |

- **`/byte-hunter`** serves the dashboard files without a login, as UnknownUser. The code that
  serves them is stored in the namespace's database, so the application needs that database's
  role. Without it the dashboard does not load. The package sets it, but it is lost when the
  application is recreated by hand.
- **`/api/byte-hunter`** needs no application roles: whoever logs in uses their own roles. That
  user needs **`%Admin_Manage:USE`** (otherwise the API answers 403 with *byte-hunter requires
  the %Admin_Manage:USE privilege*), and read access to the databases to analyse, which
  `%Admin_Manage` holders normally have through `%All` or `%Manager`.

Or check from the terminal, in `%SYS`:

```
%SYS>for a="/byte-hunter","/api/byte-hunter" { set x=##class(Security.Applications).%OpenId(a) write a,": " for i=1:1:x.MatchRoles.Count() { write x.MatchRoles.GetAt(i)," " } write ! }
```

`/byte-hunter` shows `:%DB_USER` (or `:%DB_BYTEHUNTER`), `/api/byte-hunter` nothing.

## 4. LDAP, if the customer authenticates that way

Only needed when the instance uses LDAP and the `/api/byte-hunter` web application should
accept it (by default it only allows Password authentication). This assumes LDAP
authentication is already enabled and configured at the system level (it normally is, if
other applications on the instance already use it).

**Symptom when it is missing:** the dashboard page loads, but logging in fails and the API
answers 403, even though IIS and the Web Gateway are set up correctly. This is easy to mistake
for a web server problem: at the first customer site it was the cause of the 403.

Management Portal: **System Administration › Security › Applications › Web Applications ›
/api/byte-hunter**, tick **LDAP** under allowed authentication methods (next to Password, or
instead of it), save.

Or from the terminal, in `%SYS` (`AutheEnabled` is a bitmask; LDAP is bit 11 = 2048, Password
is bit 5 = 32 — a fresh install has it at 32, so adding 2048 gives 2080; check the current
value first so a second run does not add it twice):

```
%SYS>set app = ##class(Security.Applications).%OpenId("/api/byte-hunter")
%SYS>write app.AutheEnabled
%SYS>set app.AutheEnabled = app.AutheEnabled + 2048
%SYS>do app.%Save()
```

**After an upgrade.** IPM sets the web applications back to what `module.xml` says on every install and
upgrade, `AutheEnabled` too. Since 0.26.3 byte-hunter notes the authentication methods before IPM does that
and puts them back afterwards, so LDAP, Kerberos or delegated authentication switched on here survives an
upgrade (the upgrade prints *kept the authentication methods of /api/byte-hunter*). For a few seconds during
the upgrade, only Password works. The upgrade to 0.26.3 itself already keeps them, whatever version was
installed before; upgrades to older versions do not, so tick them again after those.

## 5. Make sure the web server actually reaches IRIS

If users log in with LDAP, check step 4 first: a missing LDAP checkmark on `/api/byte-hunter`
also gives a 403.

Then rule out an IRIS-side problem: from the IRIS server itself, open
`http://<server>:<private web server port>/byte-hunter/` (IRIS's own web server, bypassing
IIS). If that works, `/byte-hunter` and `/api/byte-hunter` exist and are configured correctly
in IRIS, and the problem is entirely between the browser and IRIS.

For IIS specifically, a 403 on a *new* application that other, older CSP applications don't
have usually means IIS or the Web Gateway has never been told about it:

- **IIS handler mapping.** If the site's handler mappings route specific paths to the Web
  Gateway (CSPms.dll) rather than one wildcard mapping for the whole site, `/byte-hunter` and
  `/api/byte-hunter` need their own mapping added, the same way the existing CSP applications
  on that site are mapped. IIS Manager › site › **Handler Mappings** › add (or extend an
  existing wildcard one to cover these two paths).
- **Web Gateway Application Access.** Separately from IIS itself, the Web Gateway keeps its
  own list of which applications it will forward to IRIS. Web Gateway Management page ›
  **Server Access** › the IRIS server › **Application Access**: check `/byte-hunter` and
  `/api/byte-hunter` are allowed (or that the list allows everything on that server).
- If it is still unclear which of the two, the Web Gateway's own log (not the IRIS log) says
  explicitly why a request was rejected.

## Order

Steps 1 and 2 first; steps 3 and 4 after the package is loaded, since that creates the web
applications; step 5 last, once the applications exist in IRIS to test against.
