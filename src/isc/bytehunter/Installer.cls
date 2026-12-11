/// Install and upgrade steps, called by IPM (see module.xml)
Class isc.bytehunter.Installer
{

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
