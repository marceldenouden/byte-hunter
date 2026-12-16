/// Install and upgrade steps, called by IPM (see module.xml)
Class isc.bytehunter.Installer
{

/// The web applications of module.xml whose authentication methods an upgrade keeps
Parameter WEBAPPS = "/byte-hunter,/api/byte-hunter";

/// ^isc.bytehunter.Config("WebAppAuth") = $horolog, ("WebAppAuth", app) = AutheEnabled
Parameter WEBAPPAUTH = "WebAppAuth";

/// After Compile, before IPM configures the web applications: note the authentication methods (AutheEnabled) of
/// the ones that exist. IPM sets every attribute of module.xml again on each install and upgrade, AutheEnabled too,
/// which undoes what a site switched on there (LDAP, Kerberos, delegated); AfterInstall puts them back. Never
/// fails the install: without the note, IPM's values stay.
ClassMethod RememberWebApps() As %Status
{
    Kill ^isc.bytehunter.Config(..#WEBAPPAUTH)
    Try {
        Do ..WebAppAuth(.auth)
        If $data(auth) {
            Merge ^isc.bytehunter.Config(..#WEBAPPAUTH) = auth
            Set ^isc.bytehunter.Config(..#WEBAPPAUTH) = $horolog
        }
    } Catch ex {
        Write "byte-hunter: could not read the authentication of its web applications: ", ex.DisplayString(), !
    }
    Quit $$$OK
}

/// Put back the authentication methods RememberWebApps noted, when they are from this install (less than an
/// hour old: a note left by an install that stopped halfway is not used later). Returns the applications
/// changed back, comma separated.
ClassMethod RestoreWebApps() As %String
{
    Set changed = "", when = $get(^isc.bytehunter.Config(..#WEBAPPAUTH))
    Merge auth = ^isc.bytehunter.Config(..#WEBAPPAUTH)
    Kill ^isc.bytehunter.Config(..#WEBAPPAUTH)
    Set age = $select(when="": "", 1: ($horolog - when) * 86400 + $piece($horolog, ",", 2) - $piece(when, ",", 2))
    If (age '= "") && (age <= 3600) {
        Try {
            Set changed = ..SetWebAppAuth(.auth)
            Write:changed'="" "byte-hunter: kept the authentication methods of ", changed, " as they were before the upgrade", !
        } Catch ex {
            Write "byte-hunter: could not put back the authentication of its web applications: ", ex.DisplayString(), !
        }
    }
    Quit changed
}

/// auth(app) = AutheEnabled of the web applications of WEBAPPS that exist. Runs in %SYS.
ClassMethod WebAppAuth(Output auth) [ Private ]
{
    Kill auth
    New $Namespace
    Set $Namespace = "%SYS", apps = ..#WEBAPPS
    For i = 1:1:$length(apps, ",") {
        Set app = $piece(apps, ",", i)
        Continue:'##class(Security.Applications).Exists(app)
        Kill props
        $$$ThrowOnError(##class(Security.Applications).Get(app, .props))
        Set auth(app) = props("AutheEnabled")
    }
}

/// Set AutheEnabled of each auth(app) that differs; returns those changed, comma separated. Runs in %SYS.
ClassMethod SetWebAppAuth(ByRef auth) As %String [ Private ]
{
    New $Namespace
    Set $Namespace = "%SYS", changed = "", app = ""
    For {
        Set app = $order(auth(app), 1, value)
        Quit:app=""
        Continue:'##class(Security.Applications).Exists(app)
        Kill props
        $$$ThrowOnError(##class(Security.Applications).Get(app, .props))
        If props("AutheEnabled") '= value {
            Set props("AutheEnabled") = value
            $$$ThrowOnError(##class(Security.Applications).Modify(app, .props))
            Set changed = changed _ $select(changed="": "", 1: ", ") _ app
        }
    }
    Quit changed
}

/// Remove detail rows whose snapshot no longer exists (since 0.1.2), then rebuild the indices of
/// tables whose index definitions changed between versions, so existing snapshots stay searchable:
/// since 0.1.1 global names use exact collation (^W and ^w are different globals).
/// Cheap on a fresh install, proportional to the stored snapshots otherwise.
ClassMethod AfterInstall() As %Status
{
    Set sc = ##class(isc.bytehunter.data.Snapshot).DeleteOrphanRows()
    // deletion records written while the property order shifted (0.14.0-0.15.0 and 0.19.0)
    Do ##class(isc.bytehunter.data.Deletion).UpgradeLayout()
    For class = "isc.bytehunter.data.GlobalStat", "isc.bytehunter.data.NamespaceGlobal" {
        Set sc = $system.Status.AppendStatus(sc, $classmethod(class, "%BuildIndices"))
    }
    Do ..Security(##class(isc.bytehunter.orphans.Cleaner).#RESOURCE, ##class(isc.bytehunter.orphans.Cleaner).#AUDITEVENT, ##class(isc.bytehunter.orphans.Cleaner).#SWITCHEVENT)
    // the site's authentication methods, which IPM has just set back to module.xml's
    Do ..RestoreWebApps()
    Quit sc
}

/// The resource that allows deleting orphans, assigned to no role (an administrator gives it to the
/// people who may delete), and the audit events for deleting and for switching deleting on or off
/// (each "source,type,name"). Runs in %SYS: only % classes and Security.* from here on. A failure (no
/// right to create them) only means deleting stays impossible.
ClassMethod Security(resource As %String, deleteEvent As %String, switchEvent As %String) [ Private ]
{
    New $Namespace
    Try {
        Set $Namespace = "%SYS"
        If '##class(Security.Resources).Exists(resource) {
            Do ##class(Security.Resources).Create(resource, "byte-hunter: delete orphans", "", 0)
        }
        For event = deleteEvent, switchEvent {
            Set source = $piece(event, ","), type = $piece(event, ",", 2), name = $piece(event, ",", 3)
            If ##class(Security.Events).Exists(source, type, name) {
                Continue
            }
            Do ##class(Security.Events).Create(source, type, name, $select(event=deleteEvent: "byte-hunter deleted the orphans of a finding", 1: "byte-hunter: deleting orphans switched on or off"), 1)
        }
    } Catch ex {
        Write "byte-hunter: could not create resource ", resource, " or audit event: ", ex.DisplayString(), !
    }
}

}
