/// The orphan scan and the API, on an interop namespace with messages whose answer is known.
/// Times are set relative to now: "old" is 40 days ago, "young" 1 day ago, the minimum age 31 days.
Class isc.bytehunter.tests.Orphans Extends %UnitTest.TestCase
{

Parameter NAMESPACE = "BHORPH";

Parameter DATADB = "BHORPHDATA";

/// The scan of the test namespace
Property ScanId As %String;

/// IDs saved in the test namespace, by role
Property Ids As %String [ MultiDimensional ];

/// Checksum of the analysed globals before the scan
Property Before As %String;

Method OnBeforeAllTests() As %Status
{
    Set sc = ..CreateNamespace()
    Quit:$$$ISERR(sc) sc
    Set sc = ..CreateMessages()
    Quit:$$$ISERR(sc) sc
    // the Ens.MessageBody extent: its first ID existed 40 days ago according to the counter history
    Set db = ..#DATADB, time = $zdatetime($horolog - 40, 3)
    &sql(INSERT INTO isc_bytehunter_data.CounterHistory (Database, Location, Kind, ClassName, ReadAt, Value) VALUES (:db, '^Ens.MessageBodyD', 'id', 'Ens.MessageBody', :time, 1))
    Set ..Before = ..Checksum()
    Set sc = ##class(isc.bytehunter.API).OrphanScan(.id, {"minAgeDays": 31, "namespaces": [(..#NAMESPACE)], "wait": 1})
    Set ..ScanId = id
    Quit sc
}

Method OnAfterAllTests() As %Status
{
    Do:..ScanId'="" ##class(isc.bytehunter.data.OrphanScan).%DeleteId(..ScanId)
    Set db = ..#DATADB
    &sql(DELETE FROM isc_bytehunter_data.CounterHistory WHERE Database = :db)
    Quit ..DropNamespace()
}

Method TestScanCompleted()
{
    Set scan = ##class(isc.bytehunter.API).GetOrphanScan(..ScanId)
    Do $$$AssertEquals(scan.status, "completed", "scan completed: "_scan.message)
    Do $$$AssertEquals(scan.minAgeDays, 31)
    Do $$$AssertEquals(..Join(scan.namespaces), ..#NAMESPACE)
    Do $$$AssertEquals(..Join(scan.analyzers), "interop,deleted-classes,global-streams,file-streams,dstime,dicom-data")
}

/// Ens.StringContainer 1-10: headers point to 2 and 5 (old) and 9 (young). 1, 3 and 4 are at or
/// below 5, the highest body of an old header: orphans. 6, 7, 8 and 10 are too young to tell.
Method TestBodiesWithoutHeader()
{
    Set finding = ..Finding("body-without-header", "Ens.StringContainer")
    Do $$$AssertTrue($isobject(finding), "finding for Ens.StringContainer")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.orphans, 3)
    Do $$$AssertEquals(finding.unproven, 4)
    Do $$$AssertEquals(finding.confidence, "high")
    Do $$$AssertEquals(finding.database, ..#DATADB)
    Do $$$AssertTrue(finding.ageProof [ "highest body ID of a header", finding.ageProof)
    Set expected = ..Ids("container", 1)_","_..Ids("container", 3)_","_..Ids("container", 4)
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), expected)
    // the size is what the three objects take in their data global
    Set bytes = 0
    For i = 1, 3, 4 {
        Set bytes = bytes + $length(^|..#NAMESPACE|Ens.StringContainerD(..Ids("container", i)))
    }
    Do $$$AssertEquals(finding.bytes, bytes, "exact size of the orphans' data")
    Do $$$AssertTrue(finding.sizeExact)
}

/// The Ens.MessageBody extent has no headers; the counter history proves its first body old.
/// Its classes get a finding each.
Method TestCounterHistoryProof()
{
    Set finding = ..Finding("body-without-header", "Ens.StringRequest")
    Do $$$AssertTrue($isobject(finding), "finding for Ens.StringRequest")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.orphans, 1)
    Do $$$AssertEquals(finding.unproven, 1)
    Do $$$AssertTrue(finding.ageProof [ "counter history", finding.ageProof)
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), ..Ids("request", 1))
    Do $$$AssertTrue(finding.notes [ "Ens.MessageBody", "notes name the extent")
    Set finding = ..Finding("body-without-header", "Ens.StringResponse")
    Do $$$AssertTrue($isobject(finding), "a finding of its own for Ens.StringResponse")
    Do:$isobject(finding) $$$AssertEquals(finding.unproven, 1)
    Do $$$AssertEquals(..Finding("body-without-header", "Ens.MessageBody"), "", "no finding for the extent as a whole")
}

/// An HL7 batch with an old header on one of its documents is referenced as a whole. A standalone
/// message below the highest referenced one is an orphan.
Method TestBatchDocuments()
{
    Set finding = ..Finding("body-without-header", "EnsLib.HL7.Message")
    Do $$$AssertTrue($isobject(finding), "finding for EnsLib.HL7.Message")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.orphans, 1, "only the standalone message")
    Do $$$AssertEquals(finding.unproven, 0)
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), ..Ids("hl7", "standalone"))
    Do $$$AssertTrue(finding.notes [ "batch", "notes mention batches")
}

/// One old and one young header point to bodies that do not exist
Method TestHeadersWithoutBody()
{
    Set finding = ..Finding("header-without-body", "Ens.MessageHeader")
    Do $$$AssertTrue($isobject(finding), "finding for headers without a body")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.orphans, 1)
    Do $$$AssertEquals(finding.unproven, 1)
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), ..Ids("header", "nobody"))
}

/// Sessions 1 has headers; 99 (old) and 98 (young) have none
Method TestProcesses()
{
    Set finding = ..Finding("process-without-session", "Ens.BusinessProcess")
    Do $$$AssertTrue($isobject(finding), "finding for business processes")
    Quit:'$isobject(finding)
    Do $$$AssertEquals(finding.orphans, 1)
    Do $$$AssertEquals(finding.unproven, 1)
    Do $$$AssertEquals(finding.confidence, "medium")
    Do $$$AssertEquals(..Join(##class(isc.bytehunter.API).GetCandidates(finding.id)), ..Ids("process", 99))
}

Method TestReadOnly()
{
    Do $$$AssertEquals(..Checksum(), ..Before, "the analysed globals are unchanged")
}

/// Only 7, 31, 180 and 365 days
Method TestMinimumAge()
{
    For days = 7, 31, 180, 365 {
        Do $$$AssertStatusOK(##class(isc.bytehunter.Config).CheckMinAge(days))
    }
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.Config).CheckMinAge(30))
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.Config).Set("OrphanMinAgeDays", 30))
    Do $$$AssertEquals(##class(isc.bytehunter.Config).Get("OrphanMinAgeDays"), 31, "setting unchanged")
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).OrphanScan(.id, {"minAgeDays": 30}))
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).OrphanScan(.id, {"analyzers": ["nonsense"]}))
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).OrphanScan(.id, {"namespaces": ["NOSUCHNAMESPACE"]}))
}

/// Analyzer names as typed in the Task Manager: spaces and capitals are fine
Method TestAnalyzerNames()
{
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).OrphanScan(.id, {"analyzers": "Deleted-Classes, dstime", "namespaces": [(..#NAMESPACE)], "wait": 1}))
    Set scan = ##class(isc.bytehunter.API).GetOrphanScan(id)
    Do $$$AssertEquals(..Join(scan.analyzers), "deleted-classes,dstime")
    Do ##class(isc.bytehunter.data.OrphanScan).%DeleteId(id)
}

/// In the background; and only one at a time
Method TestBackgroundAndOneAtATime()
{
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).OrphanScan(.id, {"namespaces": [(..#NAMESPACE)], "wait": 0}))
    For i = 1:1:240 {
        Set status = ##class(isc.bytehunter.API).GetOrphanScan(id).status
        Quit:(status="completed")||(status="failed")
        Hang 0.5
    }
    Do $$$AssertEquals(status, "completed", "background scan completed")
    Do ##class(isc.bytehunter.data.OrphanScan).%DeleteId(id)

    // another process holds the lock, as a running scan does
    Job ..HoldLock(3)
    For i = 1:1:20 {
        Quit:##class(isc.bytehunter.API).IsRunning("orphans")
        Hang 0.1
    }
    Do $$$AssertTrue(##class(isc.bytehunter.API).IsRunning("orphans"), "running while the lock is held")
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).OrphanScan(.id, {"wait": 1}), "a second scan is refused")
    For i = 1:1:50 {
        Quit:'##class(isc.bytehunter.API).IsRunning("orphans")
        Hang 0.1
    }
    Do $$$AssertNotTrue(##class(isc.bytehunter.API).IsRunning("orphans"))
}

ClassMethod HoldLock(seconds As %Integer)
{
    Lock +^isc.bytehunter.OrphanScan
    Hang seconds
    Lock -^isc.bytehunter.OrphanScan
}

/// Deleting a scan removes its findings and candidates
Method TestDeleteScan()
{
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).OrphanScan(.id, {"namespaces": [(..#NAMESPACE)]}))
    &sql(SELECT COUNT(*) INTO :findings FROM isc_bytehunter_data.OrphanFinding WHERE Scan = :id)
    Do $$$AssertTrue(findings > 0, "findings stored")
    Do $$$AssertTrue($data(^isc.bytehunter.Orphans(id)), "candidates stored")
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).DeleteOrphanScan(id))
    &sql(SELECT COUNT(*) INTO :findings FROM isc_bytehunter_data.OrphanFinding WHERE Scan = :id)
    Do $$$AssertEquals(findings, 0, "findings deleted")
    Do $$$AssertNotTrue($data(^isc.bytehunter.Orphans(id)), "candidates deleted")
}

/// Scans older than the retention go, with their findings and ID lists; recent ones stay
Method TestPurge()
{
    Set old = ##class(isc.bytehunter.data.OrphanScan).%New()
    Set old.MinAgeDays = 31, old.Status = "completed", old.StartTime = $zdatetime($horolog - 100, 3)
    Do $$$AssertStatusOK(old.%Save())
    Set finding = ##class(isc.bytehunter.data.OrphanFinding).%New()
    Set finding.Scan = old, finding.Analyzer = "interop", finding.Kind = "body-without-header", finding.Orphans = 1
    Do $$$AssertStatusOK(finding.%Save())
    Set oldId = old.%Id(), findingId = finding.%Id(), ^isc.bytehunter.Orphans(oldId, findingId, 1) = 100
    Kill old, finding
    Do $$$AssertTrue(##class(isc.bytehunter.data.OrphanScan).Purge(90) >= 1, "old scan purged")
    Do $$$AssertNotTrue(##class(isc.bytehunter.data.OrphanScan).%ExistsId(oldId))
    Do $$$AssertNotTrue(##class(isc.bytehunter.data.OrphanFinding).%ExistsId(findingId), "its finding too")
    Do $$$AssertNotTrue($data(^isc.bytehunter.Orphans(oldId)), "and its ID list")
    Do $$$AssertTrue(##class(isc.bytehunter.data.OrphanScan).%ExistsId(..ScanId), "the recent scan stays")
}

/// Daily and weekly tasks with their settings
Method TestSchedule()
{
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).Schedule("orphans", {"frequency": "weekly", "day": "monday", "time": "04:30", "minAgeDays": 180}, .weekly))
    Set task = ##class(%SYS.Task).%OpenId(weekly)
    Do $$$AssertTrue($isobject(task), "weekly task created")
    If $isobject(task) {
        Do $$$AssertEquals(task.TaskClass, "isc.bytehunter.orphans.Task")
        Do $$$AssertEquals(task.TimePeriod, 1, "weekly")
        Do $$$AssertEquals(task.TimePeriodDay, 2, "Monday")
        Do $$$AssertEquals(task.DailyStartTime, $ztimeh("04:30"))
        Do $$$AssertEquals(..Setting(task, "MinAgeDays"), 180)
        Do $$$AssertEquals(task.NameSpace, $namespace)
    }
    Do $$$AssertStatusOK(##class(isc.bytehunter.API).Schedule("scan", {"time": "01:15", "mode": "exact"}, .daily))
    Set task = ##class(%SYS.Task).%OpenId(daily)
    Do $$$AssertTrue($isobject(task), "daily task created")
    If $isobject(task) {
        Do $$$AssertEquals(task.TaskClass, "isc.bytehunter.Task")
        Do $$$AssertEquals(task.TimePeriod, 0, "daily")
        Do $$$AssertEquals(task.DailyStartTime, $ztimeh("01:15"))
        Do $$$AssertEquals(..Setting(task, "Mode"), "exact")
    }
    Do:weekly'="" ##class(%SYS.Task).%DeleteId(weekly)
    Do:daily'="" ##class(%SYS.Task).%DeleteId(daily)
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).Schedule("orphans", {"frequency": "monthly"}))
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).Schedule("orphans", {"frequency": "weekly", "day": "someday"}))
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).Schedule("orphans", {"minAgeDays": 30}))
    Do $$$AssertStatusNotOK(##class(isc.bytehunter.API).Schedule("other"))
}

/// A setting of a task: Settings is $lb(name, value, name, value, ...)
Method Setting(task As %SYS.Task, name As %String) As %String [ Private ]
{
    Set settings = task.Settings, position = $listfind(settings, name)
    Quit $select(position: $listget(settings, position + 1), 1: "")
}

/// The finding of the test namespace with this kind and target
Method Finding(kind As %String, target As %String) As %DynamicObject [ Private ]
{
    Set iter = ##class(isc.bytehunter.API).GetOrphanFindings(..ScanId, ..#NAMESPACE).%GetIterator()
    While iter.%GetNext(, .finding) {
        Return:(finding.kind=kind)&&(finding.target=target) finding
    }
    Quit ""
}

Method Join(array As %DynamicArray) As %String [ Private ]
{
    Set text = "", iter = array.%GetIterator()
    While iter.%GetNext(, .value) {
        Set text = text _ $select(text="": "", 1: ",") _ value
    }
    Quit text
}

/// Every node and value of the analysed globals in the test namespace
Method Checksum() As %String [ Private ]
{
    Set crc = 0, ns = ..#NAMESPACE
    For global = "Ens.MessageHeaderD", "Ens.MessageHeaderI", "Ens.StringContainerD", "Ens.MessageBodyD", "EnsLib.H.MessageD", "Ens.BusinessProcessD" {
        Set ref = "^|""" _ ns _ """|" _ global
        Set crc = $zcrc(crc _ $get(@ref), 7)
        For {
            Set ref = $query(@ref)
            Quit:ref=""
            Set crc = $zcrc(crc _ ref _ $get(@ref), 7)
        }
    }
    Quit crc
}

/// UTC time <var>days</var> days ago, in the format of Ens.DataType.UTC
ClassMethod UTC(days As %Integer) As %String [ Private ]
{
    Set now = $ztimestamp
    Quit $zdatetime(($piece(now, ",") - days) _ "," _ $piece(now, ",", 2), 3, , 3)
}

Method CreateMessages() As %Status [ Private ]
{
    Set sc = $$$OK, old = ..UTC(40), young = ..UTC(1)
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Try {
        For i = 1:1:10 {
            Set body = ##class(Ens.StringContainer).%New("body "_i)
            $$$ThrowOnError(body.%Save())
            Set ..Ids("container", i) = body.%Id()
        }
        For i = 1:1:2 {
            Set request = ##class(Ens.StringRequest).%New()
            Set request.StringValue = "request "_i
            $$$ThrowOnError(request.%Save())
            Set ..Ids("request", i) = request.%Id()
        }
        Set response = ##class(Ens.StringResponse).%New()
        Set response.StringValue = "response"
        $$$ThrowOnError(response.%Save())
        // an HL7 batch: file > batch > two messages; then two standalone messages
        Set cr = $char(13)
        Set text = "FHS|^~\&|A|B"_cr_"BHS|^~\&|A|B"_cr_"MSH|^~\&|A|B|C|D|20260101||ADT^A01|1|P|2.5"_cr_"PID|1||123"_cr
            _ "MSH|^~\&|A|B|C|D|20260101||ADT^A01|2|P|2.5"_cr_"PID|1||456"_cr_"BTS|2"_cr_"FTS|1"_cr
        Set batch = ##class(EnsLib.HL7.Message).ImportFromString(text, .sc)
        $$$ThrowOnError(sc)
        $$$ThrowOnError(batch.%Save())
        Set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT MAX(ID) As MaxId FROM EnsLib_HL7.Message")
        Do rs.%Next()
        Set ..Ids("hl7", "member") = rs.MaxId
        Kill batch
        For role = "standalone", "referenced" {
            Set message = ##class(EnsLib.HL7.Message).ImportFromString("MSH|^~\&|A|B|C|D|20260101||ADT^A01|9|P|2.5"_cr_"PID|1||789"_cr, .sc)
            $$$ThrowOnError(sc)
            $$$ThrowOnError(message.%Save())
            Set ..Ids("hl7", role) = message.%Id()
            Kill message
        }

        Do ..Header("Ens.StringContainer", ..Ids("container", 2), old)
        Do ..Header("Ens.StringContainer", ..Ids("container", 5), old)
        Do ..Header("Ens.StringContainer", ..Ids("container", 9), young)
        Do ..Header("EnsLib.HL7.Message", ..Ids("hl7", "member"), old)
        Do ..Header("EnsLib.HL7.Message", ..Ids("hl7", "referenced"), old)
        Set ..Ids("header", "nobody") = ..Header("Ens.StringContainer", 999999, old)
        Do ..Header("Ens.StringContainer", 999998, young)

        For session = 1, 99, 98 {
            Set time = $select(session=98: young, 1: old)
            Set rs = ##class(%SQL.Statement).%ExecDirect(, "INSERT INTO Ens.BusinessProcess (%SessionId, %TimeCreated) VALUES (?, ?)", session, time)
            If rs.%SQLCODE < 0 {
                $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message))
            }
            Set ..Ids("process", session) = rs.%ROWID
        }
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

/// Save a header for a body, created at <var>time</var> (UTC), in session 1. Returns its ID.
Method Header(class As %String, bodyId As %String, time As %String) As %String [ Private ]
{
    Set header = ##class(Ens.MessageHeader).%New()
    Set header.MessageBodyClassName = class
    Set header.MessageBodyId = bodyId
    Set header.SessionId = 1
    Set header.SourceConfigName = "BHUnit", header.TargetConfigName = "BHUnit"
    Set header.TimeCreated = time
    $$$ThrowOnError(header.%Save())
    Quit header.%Id()
}

Method CreateNamespace() As %Status [ Private ]
{
    Do ..DropNamespace()
    New $Namespace
    Set $Namespace = "%SYS"
    Set sc = $$$OK
    Try {
        Set dir = ##class(%File).NormalizeDirectory($zconvert(..#DATADB, "L"), $system.Util.ManagerDirectory())
        $$$ThrowOnError(##class(%File).CreateDirectoryChain(dir) || $$$ERROR($$$GeneralError, "Cannot create "_dir))
        $$$ThrowOnError(##class(SYS.Database).CreateDatabase(dir))
        Kill props
        Set props("Directory") = dir
        $$$ThrowOnError(##class(Config.Databases).Create(..#DATADB, .props))
        Kill props
        Set props("Globals") = ..#DATADB
        Set props("Routines") = ..#DATADB
        $$$ThrowOnError(##class(Config.Namespaces).Create(..#NAMESPACE, .props))
        $$$ThrowOnError(##class(%EnsembleMgr).EnableNamespace(..#NAMESPACE, 0))
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

Method DropNamespace() As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = "%SYS"
    Do:##class(Config.Namespaces).Exists(..#NAMESPACE) ##class(Config.Namespaces).Delete(..#NAMESPACE)
    // enabling interoperability registers the namespace; deleting it does not unregister it
    Kill ^%SYS("Ensemble", "InstalledNamespace", ..#NAMESPACE)
    If ##class(Config.Databases).Get(..#DATADB, .props) {
        Set dir = props("Directory")
        Do ##class(Config.Databases).Delete(..#DATADB)
        Do ##class(SYS.Database).DismountDatabase(dir)
        Do ##class(SYS.Database).DeleteDatabase(dir)
        Do ##class(%File).RemoveDirectoryTree(dir)
    }
    Quit $$$OK
}

}
