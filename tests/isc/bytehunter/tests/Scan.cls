/// End to end test: builds a namespace with a global mapping and a subscript level
/// mapping to a second database, scans the instance and checks what was recorded.
Class isc.bytehunter.tests.Scan Extends %UnitTest.TestCase
{

Parameter NAMESPACE = "BHUNIT";

Parameter DATADB = "BHUNITDATA";

Parameter MAPDB = "BHUNITMAP";

/// Configured for the namespace, but with no database in its directory: not scanned, as a dismounted one
Parameter GONEDB = "BHUNITGONE";

Property SnapshotId As %String;

Property SampleGlobal As %String;

Method OnBeforeAllTests() As %Status
{
    Set sc = ..CreateNamespace()
    Quit:$$$ISERR(sc) sc
    Set sc = ..CreateClasses()
    Quit:$$$ISERR(sc) sc

    // about 20 MB in the default database, 2 MB through the global mapping,
    // and a global split over both databases by subscript
    For i = 1:1:20000 {
        Set ^|..#NAMESPACE|BHUnitBig(i) = $justify("", 1000)
    }
    // two globals whose names differ only in case (^W and ^w in HSREGISTRY broke the scan)
    Set ^|..#NAMESPACE|BHUnitCase = "upper", ^|..#NAMESPACE|bhunitcase = "lower"
    // product data without an owner class: categorised by name, for the hide filters
    For i = 1:1:4000 {
        Set ^|..#NAMESPACE|Ens.BHUnitMsg(i) = $justify("", 1000)
    }
    For i = 1:1:2000 {
        Set ^|..#NAMESPACE|HS.BHUnitDoc(i) = $justify("", 1000)
        Set ^|..#NAMESPACE|BHUnitMapped(i) = $justify("", 1000)
        Set ^|..#NAMESPACE|BHUnitSplit("A", i) = $justify("", 1000)
        Set ^|..#NAMESPACE|BHUnitSplit("B", i) = $justify("", 1000)
    }

    // rows for the sample class in this namespace
    Do ##class(isc.bytehunter.tests.Sample).%KillExtent()
    For i = 1:1:500 {
        Set sample = ##class(isc.bytehunter.tests.Sample).%New()
        Set sample.Payload = $justify(i, 200)
        Do sample.%Save()
    }
    Set storage = ##class(%Dictionary.CompiledStorage).%OpenId("isc.bytehunter.tests.Sample||Default")
    Set ..SampleGlobal = ##class(isc.bytehunter.collect.Classes).GlobalName(storage.DataLocation)

    // counter history outlives snapshots: start without rows of earlier test runs
    Do ..DeleteCounterHistory()
    Set sc = ##class(isc.bytehunter.Collector).Run("fast", .id)
    Set ..SnapshotId = id
    Quit sc
}

Method OnAfterAllTests() As %Status
{
    Do ##class(isc.bytehunter.tests.Sample).%KillExtent()
    Do:..SnapshotId'="" ##class(isc.bytehunter.data.Snapshot).%DeleteId(..SnapshotId)
    Do ..DeleteCounterHistory()
    Quit ..DropNamespace()
}

/// The counter history of the test databases, which are dropped after the tests
Method DeleteCounterHistory() [ Private ]
{
    Set data = ..#DATADB, map = ..#MAPDB
    &sql(DELETE FROM isc_bytehunter_data.CounterHistory WHERE Database IN (:data, :map))
}

Method TestSnapshotCompleted()
{
    Set snapshot = ##class(isc.bytehunter.data.Snapshot).%OpenId(..SnapshotId)
    Do $$$AssertEquals(snapshot.Status, "completed", "Snapshot completed: "_snapshot.Message)
    Do $$$AssertTrue(snapshot.DatabaseCount >= 3)
    Do $$$AssertTrue(snapshot.TotalFileMB > 0)
}

/// A database the namespace maps to but that cannot be scanned: listed for the namespace, without globals
Method TestUnscannedDatabase()
{
    Set id = ..SnapshotId, ns = ..#NAMESPACE, db = ..#GONEDB
    &sql(SELECT Roles, GlobalCount, SharedVariant INTO :roles, :count, :variant FROM isc_bytehunter_data.NamespaceDatabase
         WHERE Snapshot = :id AND Namespace = :ns AND Database = :db)
    Do $$$AssertEquals(SQLCODE, 0, "the unscanned database is listed for the namespace")
    Do $$$AssertEquals($get(roles), "mapped")
    Do $$$AssertEquals($get(count), "", "no global count")
    Do $$$AssertNotTrue($get(variant), "not a shared variant")
}

Method TestGlobalSize()
{
    Set id = ..SnapshotId, db = ..#DATADB
    &sql(SELECT AllocatedMB INTO :mb FROM isc_bytehunter_data.GlobalStat WHERE Snapshot = :id AND Database = :db AND Name = 'BHUnitBig')
    Do $$$AssertEquals(SQLCODE, 0, "^BHUnitBig recorded")
    // 20000 x 1000 bytes is about 19 MB, allow for block overhead
    Do $$$AssertTrue((mb > 18) && (mb < 30), "^BHUnitBig is about 20 MB: "_$get(mb))
}

/// Global names are case-sensitive: both must be recorded, in GlobalStat and NamespaceGlobal
Method TestCaseSensitiveGlobalNames()
{
    Set id = ..SnapshotId, db = ..#DATADB, ns = ..#NAMESPACE
    For name = "BHUnitCase", "bhunitcase" {
        &sql(SELECT COUNT(*) INTO :count FROM isc_bytehunter_data.GlobalStat WHERE Snapshot = :id AND Database = :db AND Name = :name)
        Do $$$AssertEquals(count, 1, "GlobalStat has ^"_name)
        &sql(SELECT COUNT(*) INTO :count FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = :id AND Namespace = :ns AND GlobalName = :name)
        Do $$$AssertEquals(count, 1, "NamespaceGlobal has ^"_name)
    }
}

/// A reset snapshot table leaves detail rows behind; a new snapshot reusing the ID must not collide
Method TestStaleRowsUnderReusedId()
{
    Set db = ..#DATADB
    Set storage = ##class(%Dictionary.CompiledStorage).%OpenId("isc.bytehunter.data.Snapshot||Default")
    Set nextId = $get(@storage.IdLocation) + 1
    &sql(INSERT INTO isc_bytehunter_data.GlobalStat (Snapshot, Database, Name, AllocatedMB) VALUES (:nextId, :db, 'BHUnitBig', 1))
    Do $$$AssertEquals(SQLCODE, 0, "stale row stored under the next snapshot ID")
    Do $$$AssertStatusOK(##class(isc.bytehunter.Collector).Run("fast", .id))
    Do $$$AssertEquals(id, nextId, "scan reused the ID")
    &sql(SELECT Status, AllocatedMB INTO :status, :mb FROM isc_bytehunter_data.GlobalStat g, isc_bytehunter_data.Snapshot s
         WHERE s.ID = :id AND g.Snapshot = s.ID AND g.Database = :db AND g.Name = 'BHUnitBig')
    Do $$$AssertEquals($get(status), "completed")
    Do $$$AssertTrue($get(mb) > 1, "the scan's own size, not the stale row")
    Do ##class(isc.bytehunter.data.Snapshot).%DeleteId(id)

    // rows of a snapshot that does not exist are removed
    Set missing = nextId + 1000000
    &sql(INSERT INTO isc_bytehunter_data.GlobalStat (Snapshot, Database, Name, AllocatedMB) VALUES (:missing, :db, 'BHUnitBig', 1))
    Do $$$AssertStatusOK(##class(isc.bytehunter.data.Snapshot).DeleteOrphanRows(.count))
    Do $$$AssertTrue(count >= 1, "orphan rows deleted: "_count)
    &sql(SELECT COUNT(*) INTO :left FROM isc_bytehunter_data.GlobalStat WHERE Snapshot = :missing)
    Do $$$AssertEquals(left, 0)
}

Method TestNamespaceSeesMappedDatabase()
{
    Set id = ..SnapshotId, ns = ..#NAMESPACE, mapDb = ..#MAPDB
    &sql(SELECT Roles INTO :roles FROM isc_bytehunter_data.NamespaceDatabase WHERE Snapshot = :id AND Namespace = :ns AND Database = :mapDb)
    Do $$$AssertEquals(SQLCODE, 0, "mapped database belongs to the namespace")
    Do $$$AssertEquals($get(roles), "mapped")

    &sql(SELECT COUNT(*) INTO :count FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = :id AND Namespace = :ns AND Database = :mapDb AND GlobalName = 'BHUnitMapped')
    Do $$$AssertEquals(count, 1, "^BHUnitMapped seen in the mapped database")

    // USER does not map the global, so must not see it
    &sql(SELECT COUNT(*) INTO :count FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = :id AND Namespace <> :ns AND GlobalName = 'BHUnitMapped')
    Do $$$AssertEquals(count, 0, "other namespaces do not see ^BHUnitMapped")
}

Method TestSubscriptLevelMapping()
{
    Set id = ..SnapshotId, ns = ..#NAMESPACE
    Set rs = ##class(%SQL.Statement).%ExecDirect(, "SELECT Database, SubscriptMapped FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = ? AND Namespace = ? AND GlobalName = 'BHUnitSplit' ORDER BY Database", id, ns)
    Set found = ""
    While rs.%Next() {
        Set found = found _ $listbuild(rs.Database)
        Do $$$AssertTrue(rs.SubscriptMapped, "^BHUnitSplit flagged in "_rs.Database)
    }
    Do $$$AssertEquals($listtostring(found), ..#DATADB_","_..#MAPDB, "^BHUnitSplit seen in both databases")
}

Method TestClassAttribution()
{
    Set id = ..SnapshotId, ns = $namespace, global = ..SampleGlobal
    &sql(SELECT ClassName, Category INTO :class, :category FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = :id AND Namespace = :ns AND GlobalName = :global)
    Do $$$AssertEquals(SQLCODE, 0, "^"_global_" recorded in "_ns)
    Do $$$AssertEquals($get(class), "isc.bytehunter.tests.Sample")
    // the sample class lives in byte-hunter's own package
    Do $$$AssertEquals($get(category), "Byte Hunter")
}

/// Classes compiled in the test namespace, where byte-hunter itself is not installed
Method TestClassAttributionOtherNamespace()
{
    Set id = ..SnapshotId, ns = ..#NAMESPACE
    &sql(SELECT ClassName, Category INTO :class, :category FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = :id AND Namespace = :ns AND GlobalName = 'BHUnit.ThingD')
    Do $$$AssertEquals(SQLCODE, 0, "^BHUnit.ThingD recorded in "_ns)
    Do $$$AssertEquals($get(class), "BHUnit.Thing")
    Do $$$AssertEquals($get(category), "Application")
}

/// ^CacheStream holds the streams of many classes: no class owns it, and no class is charged for it
Method TestSharedStreamGlobal()
{
    Set id = ..SnapshotId, ns = ..#NAMESPACE
    Do $$$AssertStatusOK(##class(isc.bytehunter.collect.Classes).Collect(ns, .owners))
    Do $$$AssertTrue($data(owners("BHUnit.AttachmentD")), "the class still owns its data global")
    Do $$$AssertNotTrue($data(owners("CacheStream")), "no owner for ^CacheStream: "_$listget($get(owners("CacheStream"))))

    &sql(SELECT ClassName, Category, AllocatedMB INTO :class, :category, :mb FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = :id AND Namespace = :ns AND GlobalName = 'CacheStream')
    Do $$$AssertEquals(SQLCODE, 0, "^CacheStream recorded in "_ns)
    Do $$$AssertEquals($get(class), "")
    Do $$$AssertEquals($get(category), "Unattributed")
    Do $$$AssertTrue($get(mb) > 1, "both streams in ^CacheStream: "_$get(mb)_" MB")

    &sql(SELECT AllocatedMB INTO :classMB FROM isc_bytehunter_data.ClassStat WHERE Snapshot = :id AND Namespace = :ns AND ClassName = 'BHUnit.Attachment')
    Do $$$AssertEquals(SQLCODE, 0, "ClassStat for BHUnit.Attachment")
    Do $$$AssertTrue($get(classMB) < 0.5, "the class is not charged for ^CacheStream: "_$get(classMB)_" MB")

    Set detail = ##class(isc.bytehunter.Query).Namespace(id, ns, 0, 0)
    Set row = ..Find(detail.globals, "global", "CacheStream")
    Do $$$AssertTrue($isobject(row) && row.sharedStream, "flagged as shared stream storage")
}

/// The live ^CacheStream count: streams, sizes before compression, largest first, possible classes
Method TestSharedStreamContents()
{
    Set result = ##class(isc.bytehunter.Streams).Shared(..#NAMESPACE)
    Do $$$AssertEquals(result.database, ..#DATADB)
    Do $$$AssertTrue(result.complete)
    Do $$$AssertEquals(result.streams, 24, "2 large, 21 small and 1 legacy stream")
    Do $$$AssertEquals(result.unknownSize, 0, "the legacy layout has a size too")
    // 2 x 32 chunks of 32,000 characters, plus 22 short ones
    Do $$$AssertTrue($zabs(result.sizeMB - (2 * 32 * 32000 / 1048576)) < 0.001, "size before compression: "_result.sizeMB)

    Do $$$AssertEquals(result.largest.%Size(), ##class(isc.bytehunter.Streams).#LARGEST, "only the largest are listed")
    Set first = result.largest.%Get(0), second = result.largest.%Get(1), third = result.largest.%Get(2)
    Do $$$AssertEquals(first.sizeMB, 32 * 32000 / 1048576)
    Do $$$AssertEquals(second.sizeMB, 32 * 32000 / 1048576)
    Do $$$AssertTrue(third.sizeMB < 0.001, "then the small ones")

    Set class = ..Find(result.classes, "className", "BHUnit.Attachment")
    Do $$$AssertTrue($isobject(class), "the class whose storage names ^CacheStream is listed")
    Do $$$AssertEquals($select($isobject(class): class.kind, 1: ""), "location")
}

/// The space of byte-hunter's own tables, shared out over the snapshots by their rows
Method TestSnapshotSizes()
{
    Set result = ##class(isc.bytehunter.Query).SnapshotSizes()
    Do $$$AssertTrue(result.databases.%Size() >= 1, "database of the tables: "_..Join(result.databases))
    Do $$$AssertTrue(result.totalMB > 0, "tables take space: "_result.totalMB)
    Set row = ..Find(result.snapshots, "id", ..SnapshotId), sum = 0
    Do $$$AssertTrue($isobject(row) && (row.sizeMB > 0), "the test snapshot has a size")
    Set iter = result.snapshots.%GetIterator()
    While iter.%GetNext(, .s) {
        Set sum = sum + s.sizeMB
    }
    // rows of deleted snapshots can still take some of it
    Do $$$AssertTrue(sum <= (result.totalMB + 0.001), "the shares add up to at most the total: "_sum_" of "_result.totalMB)
    // far below the instance totals the snapshot records
    Set snapshot = ##class(isc.bytehunter.data.Snapshot).%OpenId(..SnapshotId)
    Do $$$AssertTrue($isobject(row) && (row.sizeMB < snapshot.TotalAllocatedMB), "own size is not the instance's")
}

/// ID and stream counters per database, the age proof of the orphan scan: a row for every new or
/// changed counter, kept when the snapshot goes, purged with its own retention
Method TestCounterHistory()
{
    Set id = ..SnapshotId, db = ..#DATADB, ns = ..#NAMESPACE
    // the first scan records every counter. BHUnit.Thing: 300 objects saved before it
    &sql(SELECT Kind, ClassName, Value, Namespace INTO :kind, :class, :value, :seenIn FROM isc_bytehunter_data.CounterHistory
         WHERE Snapshot = :id AND Database = :db AND Location = '^BHUnit.ThingD')
    Do $$$AssertEquals(SQLCODE, 0, "ID counter of BHUnit.Thing recorded")
    Do $$$AssertEquals($get(kind), "id")
    Do $$$AssertEquals($get(class), "BHUnit.Thing")
    Do $$$AssertEquals($get(value), 300)
    Do $$$AssertEquals($get(seenIn), ns)
    // 50 of the 200 BHUnit.Plain objects were deleted: the counter still says 200
    &sql(SELECT Value INTO :value FROM isc_bytehunter_data.CounterHistory WHERE Snapshot = :id AND Database = :db AND Location = '^BHUnit.PlainD')
    Do $$$AssertEquals($get(value), 200)

    // ^CacheStream: no owner class. Saving streams hands out more IDs than are kept, so the
    // counter is at or above the highest stored ID, which is what the age proof needs.
    &sql(SELECT Kind, ClassName, Value INTO :kind, :class, :value FROM isc_bytehunter_data.CounterHistory
         WHERE Snapshot = :id AND Database = :db AND Location = '^CacheStream')
    Do $$$AssertEquals(SQLCODE, 0, "^CacheStream counter recorded")
    Do $$$AssertEquals($get(kind), "stream")
    Do $$$AssertEquals($get(class), "")
    Set highest = $order(^|ns|CacheStream(""), -1)
    Do $$$AssertTrue(($get(value) >= highest) && (highest >= 24), "counter "_$get(value)_" covers the highest stream ID "_highest)

    // once per database, and none in system databases
    &sql(SELECT COUNT(*) INTO :count FROM isc_bytehunter_data.CounterHistory WHERE Snapshot = :id AND Location = '^BHUnit.ThingD')
    Do $$$AssertEquals(count, 1, "recorded once although several namespaces may see it")
    &sql(SELECT COUNT(*) INTO :count FROM isc_bytehunter_data.CounterHistory c, isc_bytehunter_data.DatabaseStat d
         WHERE c.Snapshot = :id AND d.Snapshot = :id AND d.Name = c.Database AND d.IsSystem = 1)
    Do $$$AssertEquals(count, 0, "no counters in system databases")
    &sql(SELECT COUNT(*) INTO :count FROM isc_bytehunter_data.CounterHistory WHERE Snapshot = :id AND ClassName %STARTSWITH 'isc.bytehunter.')
    Do $$$AssertEquals(count, 0, "none of byte-hunter's own tables")

    // a scan with nothing changed adds nothing
    Do $$$AssertStatusOK(##class(isc.bytehunter.Collector).Run("fast", .unchanged))
    &sql(SELECT COUNT(*) INTO :count FROM isc_bytehunter_data.CounterHistory WHERE Snapshot = :unchanged AND Database = :db AND Location IN ('^BHUnit.ThingD', '^BHUnit.PlainD'))
    Do $$$AssertEquals(count, 0, "unchanged counters are not stored again")

    // a counter that moved gets a row, and the value at a time is the latest row at or before it
    Do ..AddThings(5)
    Set before = $zdatetime($horolog, 3)
    // times have whole seconds: read the counter after "before"
    Hang 1.1
    Do $$$AssertStatusOK(##class(isc.bytehunter.Collector).Run("fast", .changed))
    Set current = $get(^|ns|BHUnit.ThingD)
    &sql(SELECT Value INTO :value FROM isc_bytehunter_data.CounterHistory WHERE Snapshot = :changed AND Database = :db AND Location = '^BHUnit.ThingD')
    Do $$$AssertEquals($get(value), current, "the new value is stored")
    Do $$$AssertEquals(##class(isc.bytehunter.data.CounterHistory).ValueAt(db, "^BHUnit.ThingD", $zdatetime($horolog, 3)), current)
    Do $$$AssertEquals(##class(isc.bytehunter.data.CounterHistory).ValueAt(db, "^BHUnit.ThingD", before), current - 5, "before the scan: the value before")
    Do $$$AssertEquals(##class(isc.bytehunter.data.CounterHistory).ValueAt(db, "^BHUnit.ThingD", "2000-01-01 00:00:00"), "", "no value before the first row")

    // deleting the snapshots keeps the history
    Do ##class(isc.bytehunter.data.Snapshot).%DeleteId(unchanged)
    Do ##class(isc.bytehunter.data.Snapshot).%DeleteId(changed)
    &sql(SELECT COUNT(*) INTO :count FROM isc_bytehunter_data.CounterHistory WHERE Snapshot = :changed)
    Do $$$AssertTrue(count >= 1, "rows stay when their snapshot is deleted")

    // purge: rows older than the retention go, except the latest one before the cutoff
    For days = 500, 450, 10 {
        Set time = $zdatetime($horolog - days, 3), value = 1000 - days
        &sql(INSERT INTO isc_bytehunter_data.CounterHistory (Database, Location, Kind, ReadAt, Value) VALUES (:db, '^BHUnit.OldD', 'id', :time, :value))
    }
    Do $$$AssertTrue(##class(isc.bytehunter.data.CounterHistory).Purge(400) >= 1, "old rows deleted")
    &sql(SELECT COUNT(*) INTO :count FROM isc_bytehunter_data.CounterHistory WHERE Database = :db AND Location = '^BHUnit.OldD')
    Do $$$AssertEquals(count, 2, "the latest row before the cutoff and the recent one remain")
    Do $$$AssertEquals(##class(isc.bytehunter.data.CounterHistory).ValueAt(db, "^BHUnit.OldD", $zdatetime($horolog - 420, 3)), 550, "value at a time before the cutoff still known")
    Do $$$AssertEquals(##class(isc.bytehunter.data.CounterHistory).ValueAt(db, "^BHUnit.OldD", $zdatetime($horolog - 480, 3)), "", "older than the kept row: unknown")
    &sql(DELETE FROM isc_bytehunter_data.CounterHistory WHERE Database = :db AND Location = '^BHUnit.OldD')
}

Method TestObjectCounts()
{
    Set id = ..SnapshotId, ns = ..#NAMESPACE
    // bitmap extent index: exact count
    &sql(SELECT ObjectCount, CountMethod, GlobalCount INTO :count, :method, :globals FROM isc_bytehunter_data.ClassStat WHERE Snapshot = :id AND Namespace = :ns AND ClassName = 'BHUnit.Thing')
    Do $$$AssertEquals(SQLCODE, 0, "ClassStat for BHUnit.Thing")
    Do $$$AssertEquals($get(count), 300)
    Do $$$AssertEquals($get(method), "exact")
    Do $$$AssertEquals($get(globals), 2, "data and index global")
    // no bitmap extent: IDs issued, the 50 deleted objects still count
    &sql(SELECT ObjectCount, CountMethod INTO :count, :method FROM isc_bytehunter_data.ClassStat WHERE Snapshot = :id AND Namespace = :ns AND ClassName = 'BHUnit.Plain')
    Do $$$AssertEquals(SQLCODE, 0, "ClassStat for BHUnit.Plain")
    Do $$$AssertEquals($get(count), 200)
    Do $$$AssertEquals($get(method), "ids")
}

Method TestQueries()
{
    Set namespaces = ##class(isc.bytehunter.Query).Namespaces(..SnapshotId)
    Set found = 0
    Set iter = namespaces.%GetIterator()
    While iter.%GetNext(, .row) {
        Set:row.namespace=..#NAMESPACE found = 1
    }
    Do $$$AssertTrue(found, "namespace listed")

    Set detail = ##class(isc.bytehunter.Query).Namespace(..SnapshotId, ..#NAMESPACE, 0, 5)
    Do $$$AssertEquals(detail.globals.%Get(0).global, "BHUnitBig", "largest global first")
    Do $$$AssertEquals(detail.globals.%Get(0).category, "Unattributed")

    Set tree = ##class(isc.bytehunter.Query).Tree(..SnapshotId, ..#NAMESPACE)
    Do $$$AssertTrue(tree.children.%Size() >= 2, "tree has the data and mapped databases")
}

/// Hiding categories leaves their globals out of every view, but not the physical sizes
Method TestHideCategories()
{
    Set id = ..SnapshotId, ns = ..#NAMESPACE
    Set hide = $listbuild("Interoperability", "HealthShare")
    &sql(SELECT Category INTO :category FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = :id AND Namespace = :ns AND GlobalName = 'Ens.BHUnitMsg')
    Do $$$AssertEquals($get(category), "Interoperability")
    &sql(SELECT Category INTO :category FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = :id AND Namespace = :ns AND GlobalName = 'HS.BHUnitDoc')
    Do $$$AssertEquals($get(category), "HealthShare")

    // namespace totals
    Set all = ..Find(##class(isc.bytehunter.Query).Namespaces(id), "namespace", ns)
    Set shown = ..Find(##class(isc.bytehunter.Query).Namespaces(id, 0, hide), "namespace", ns)
    Do $$$AssertEquals(all.hiddenGlobalCount, 0, "nothing hidden without hide")
    Do $$$AssertEquals(shown.hiddenGlobalCount, 2, "two globals hidden")
    Do $$$AssertEquals(all.globalCount - shown.globalCount, 2)
    Do $$$AssertTrue(shown.hiddenMB > 5, "about 6 MB hidden: "_shown.hiddenMB)
    Do $$$AssertEquals(all.allocatedMB - shown.allocatedMB, shown.hiddenMB)

    // namespace detail: no hidden globals or categories, database seen without them, file size unchanged
    Set full = ##class(isc.bytehunter.Query).Namespace(id, ns, 0, 1000)
    Set detail = ##class(isc.bytehunter.Query).Namespace(id, ns, 0, 1000, hide)
    Do $$$AssertTrue($isobject(..Find(full.globals, "global", "Ens.BHUnitMsg")), "listed without hide")
    Do $$$AssertEquals(..Find(detail.globals, "global", "Ens.BHUnitMsg"), "", "^Ens.BHUnitMsg hidden")
    Do $$$AssertEquals(..Find(detail.globals, "global", "HS.BHUnitDoc"), "", "^HS.BHUnitDoc hidden")
    Do $$$AssertTrue($isobject(..Find(detail.globals, "global", "BHUnitBig")), "other globals stay")
    Do $$$AssertEquals(..Find(detail.categories, "category", "Interoperability"), "")
    Do $$$AssertEquals(..Find(detail.categories, "category", "HealthShare"), "")
    Set fullDb = ..Find(full.databases, "name", ..#DATADB), db = ..Find(detail.databases, "name", ..#DATADB)
    Do $$$AssertEquals(fullDb.allocatedMB - db.allocatedMB, shown.hiddenMB, "database seen without the hidden globals")
    Do $$$AssertEquals(fullDb.globalCount - db.globalCount, 2)
    Do $$$AssertEquals(db.sizeMB, fullDb.sizeMB, "file size is physical")

    // treemap
    Set tree = ##class(isc.bytehunter.Query).Tree(id, ns, 0, hide)
    Set dbNode = ..Find(tree.children, "name", ..#DATADB)
    Do $$$AssertTrue($isobject(dbNode), "data database in the tree")
    Do:$isobject(dbNode) $$$AssertEquals(..Find(dbNode.children, "name", "Interoperability"), "", "no Interoperability in the tree")

    // class growth: hiding Application leaves out the test classes
    Set growth = ##class(isc.bytehunter.Query).ClassGrowth(id, ns, , 0, 0, 1000, $listbuild("Application"))
    Do $$$AssertEquals(..Find(growth.classes, "className", "BHUnit.Thing"), "", "Application classes hidden")
}

Method TestCompareAndPurge()
{
    // grow the big global and take a second snapshot
    For i = 20001:1:30000 {
        Set ^|..#NAMESPACE|BHUnitBig(i) = $justify("", 1000)
    }
    For i = 4001:1:5000 {
        Set ^|..#NAMESPACE|Ens.BHUnitMsg(i) = $justify("", 1000)
    }
    Do ..AddThings(100)
    Do $$$AssertStatusOK(##class(isc.bytehunter.Collector).Run("fast", .second))
    Set result = ##class(isc.bytehunter.Query).Compare(..SnapshotId, second, 5)
    Set top = result.globals.%Get(0)
    Do $$$AssertEquals(top.global, "BHUnitBig", "largest change first")
    Do $$$AssertTrue(top.deltaMB > 8, "grew about 10 MB: "_top.deltaMB)
    Set all = ##class(isc.bytehunter.Query).Compare(..SnapshotId, second, 100000)
    Do $$$AssertTrue($isobject(..Find(all.globals, "global", "Ens.BHUnitMsg")), "^Ens.BHUnitMsg grew")
    Set hidden = ##class(isc.bytehunter.Query).Compare(..SnapshotId, second, 100000, $listbuild("Interoperability"))
    Do $$$AssertEquals(..Find(hidden.globals, "global", "Ens.BHUnitMsg"), "", "growth of hidden category left out")
    Do $$$AssertEquals(hidden.globals.%Get(0).global, "BHUnitBig")
    Do $$$AssertEquals(hidden.databases.%Size(), all.databases.%Size(), "database rows are physical")

    Set growth = ##class(isc.bytehunter.Query).ClassGrowth(second, ..#NAMESPACE, ..SnapshotId)
    Set thing = ""
    Set iter = growth.classes.%GetIterator()
    While iter.%GetNext(, .row) {
        Set:row.className="BHUnit.Thing" thing = row
    }
    Do $$$AssertTrue($isobject(thing), "BHUnit.Thing in class growth")
    Do:$isobject(thing) $$$AssertEquals(thing.deltaObjects, 100)
    Do $$$AssertEquals(growth.snapshots.%Size(), 2)

    // deleting a snapshot removes its rows
    Do $$$AssertStatusOK(##class(isc.bytehunter.data.Snapshot).%DeleteId(second))
    &sql(SELECT COUNT(*) INTO :count FROM isc_bytehunter_data.GlobalStat WHERE Snapshot = :second)
    Do $$$AssertEquals(count, 0, "GlobalStat rows deleted")
    &sql(SELECT COUNT(*) INTO :count FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = :second)
    Do $$$AssertEquals(count, 0, "NamespaceGlobal rows deleted")
    &sql(SELECT COUNT(*) INTO :count FROM isc_bytehunter_data.ClassStat WHERE Snapshot = :second)
    Do $$$AssertEquals(count, 0, "ClassStat rows deleted")
}

/// Pending IRIS BI changes per class, read live from ^OBJ.DSTIME
Method TestDSTime()
{
    Set ns = ..#NAMESPACE, id = ..SnapshotId
    &sql(SELECT Category INTO :category FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = :id AND Namespace = :ns AND GlobalName = 'OBJ.DSTIME')
    Do $$$AssertEquals($get(category), "Analytics", "^OBJ.DSTIME is Analytics")

    Set result = ##class(isc.bytehunter.DSTime).Pending(ns)
    Do $$$AssertTrue(result.complete)
    Do $$$AssertEquals(..Join(result.databases), ..#DATADB_","_..#MAPDB, "own database and the subscript mapped one")
    Do $$$AssertEquals(result.sharedWith.%Size(), 0, "no other namespace uses the test databases")
    Do $$$AssertEquals(result.total, 9)
    Set tracked = ..Find(result.classes, "className", "BHUnit.Tracked")
    Do $$$AssertTrue($isobject(tracked), "BHUnit.Tracked listed")
    Quit:'$isobject(tracked)
    Do $$$AssertEquals(tracked.pending, 3)
    Do $$$AssertEquals(tracked.inserts, 1)
    Do $$$AssertEquals(tracked.updates, 1)
    Do $$$AssertEquals(tracked.deletes, 1)
    Do $$$AssertEquals(tracked.share, 3 / 9)
    Do $$$AssertEquals(tracked.database, ..#DATADB)
    Do $$$AssertEquals(tracked.classExists, 1)
    Do $$$AssertEquals(tracked.cubes.%Size(), 0, "no cube")
    Set gone = ..Find(result.classes, "className", "BHUnit.Gone")
    Do $$$AssertTrue($isobject(gone), "BHUnit.Gone listed")
    Do:$isobject(gone) $$$AssertEquals(gone.classExists, 0, "deleted class")
    // GetGlobalDest ignores subscript level mappings, the count must not
    Set mapped = ..Find(result.classes, "className", "BHUnit.Mapped")
    Do $$$AssertTrue($isobject(mapped), "subscript mapped class listed")
    Do:$isobject(mapped) $$$AssertEquals(mapped.pending, 4)
    Do:$isobject(mapped) $$$AssertEquals(mapped.database, ..#MAPDB)
    Do $$$AssertEquals(result.classes.%Get(0).className, "BHUnit.Mapped", "largest first")
}

/// IsRunning and MarkDeadScans hold the scan lock for a moment, and the REST call that starts a
/// scan runs MarkDeadScans right after starting the job: the job must wait for such a short hold,
/// not fail as "A scan is already running" although none is
Method TestScanWaitsForShortLockHold()
{
    // hold the lock as a status check does, while the job starts
    Lock +^isc.bytehunter.Scan
    Set sc = ##class(isc.bytehunter.Collector).Start("fast", .id)
    Hang 1
    Lock -^isc.bytehunter.Scan
    Do $$$AssertStatusOK(sc)
    For i = 1:1:120 {
        Set status = ##class(isc.bytehunter.data.Snapshot).StatusGetStored(id)
        Quit:(status="completed")||(status="failed")
        Hang 0.5
    }
    Do $$$AssertEquals(status, "completed", "scan completed: "_##class(isc.bytehunter.data.Snapshot).MessageGetStored(id))
    Do ##class(isc.bytehunter.data.Snapshot).%DeleteId(id)
}

/// System databases are stored once per distinct view in SharedGlobal, not per namespace, and every
/// namespace still reads exactly the globals a scan without sharing records
Method TestSharedSystemDatabases()
{
    Set saved = ##class(isc.bytehunter.Config).Get("ShareSystemDatabases")
    Try {
        // two scans right after each other, with and without sharing
        Do ##class(isc.bytehunter.Config).Set("ShareSystemDatabases", 1)
        Do $$$AssertStatusOK(##class(isc.bytehunter.Collector).Run("fast", .shared))
        Do ##class(isc.bytehunter.Config).Set("ShareSystemDatabases", 0)
        Do $$$AssertStatusOK(##class(isc.bytehunter.Collector).Run("fast", .plain))
        Do ##class(isc.bytehunter.Config).Set("ShareSystemDatabases", saved)

        &sql(SELECT COUNT(*) INTO :rows FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = :shared AND IsSystem = 1)
        Do $$$AssertEquals(rows, 0, "no system database rows per namespace when shared")
        &sql(SELECT COUNT(*) INTO :rows FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = :plain AND IsSystem = 1)
        Do $$$AssertTrue(rows > 0, "system database rows per namespace without sharing: "_rows)
        &sql(SELECT COUNT(*) INTO :rows FROM isc_bytehunter_data.SharedGlobal WHERE Snapshot = :plain)
        Do $$$AssertEquals(rows, 0, "no shared rows without sharing")
        // %SYS sees all of IRISSYS, the other namespaces only its ^% globals
        &sql(SELECT COUNT(DISTINCT Variant) INTO :variants FROM isc_bytehunter_data.SharedGlobal WHERE Snapshot = :shared AND Database = 'IRISSYS')
        Do $$$AssertTrue(variants >= 2, "IRISSYS seen in more than one way: "_variants)

        Set namespaces = 0, differences = 0
        Set iter = ##class(isc.bytehunter.Query).Namespaces(plain, 1).%GetIterator()
        While iter.%GetNext(, .row) {
            Set namespace = row.namespace, namespaces = namespaces + 1
            Kill seen
            For side = 1, 2 {
                Set detail = ##class(isc.bytehunter.Query).Namespace($select(side=1: shared, 1: plain), namespace, 1, 0)
                // the globals of each database add up to the totals stored while scanning
                Kill perDb
                Set globals = detail.globals.%GetIterator()
                While globals.%GetNext(, .g) {
                    // sizes change between two scans, the rest must not
                    Set seen(g.database, g.global, side) = $listbuild(g.category, g.className, g.classCount, g.subscriptMapped, g.isSystem)
                    Set perDb(g.database) = $get(perDb(g.database)) + 1
                }
                Set dbs = detail.databases.%GetIterator()
                While dbs.%GetNext(, .db) {
                    If +$get(perDb(db.name)) '= +db.globalCount {
                        Set differences = differences + 1
                        Do $$$LogMessage(namespace_" "_db.name_" side "_side_": "_$get(perDb(db.name))_" globals read, "_db.globalCount_" stored")
                    }
                }
            }
            Set db = ""
            For {
                Set db = $order(seen(db))
                Quit:db=""
                // IRISTEMP holds temporary globals that come and go between two scans
                Continue:db="IRISTEMP"
                Set global = ""
                For {
                    Set global = $order(seen(db, global))
                    Quit:global=""
                    Continue:$get(seen(db, global, 1))=$get(seen(db, global, 2))
                    Set differences = differences + 1
                    Do $$$LogMessage(namespace_" "_db_" ^"_global_" shared="_$listtostring($get(seen(db, global, 1), $listbuild("-")))_" plain="_$listtostring($get(seen(db, global, 2), $listbuild("-"))))
                }
            }
        }
        Do $$$AssertTrue(namespaces > 2, namespaces_" namespaces compared")
        Do $$$AssertEquals(differences, 0, "shared and unshared snapshots read the same globals")

        // deleting a snapshot removes its shared rows
        Do $$$AssertStatusOK(##class(isc.bytehunter.data.Snapshot).%DeleteId(shared))
        &sql(SELECT COUNT(*) INTO :rows FROM isc_bytehunter_data.SharedGlobal WHERE Snapshot = :shared)
        Do $$$AssertEquals(rows, 0, "SharedGlobal rows deleted")
        Do ##class(isc.bytehunter.data.Snapshot).%DeleteId(plain)
    } Catch ex {
        Do $$$AssertFailure(ex.DisplayString())
    }
    Do ##class(isc.bytehunter.Config).Set("ShareSystemDatabases", saved)
}

/// Values of a dynamic array, comma separated
Method Join(array As %DynamicArray) As %String [ Private ]
{
    Set text = "", iter = array.%GetIterator()
    While iter.%GetNext(, .value) {
        Set text = text _ $select(text="": "", 1: ",") _ value
    }
    Quit text
}

/// First element of <var>array</var> whose <var>key</var> is <var>value</var>, "" when none
Method Find(array As %DynamicArray, key As %String, value As %String) As %DynamicObject [ Private ]
{
    Set iter = array.%GetIterator()
    While iter.%GetNext(, .row) {
        Return:row.%Get(key)=value row
    }
    Quit ""
}

/// BHUnit.Thing has a bitmap index (so a bitmap extent), BHUnit.Plain has not
Method CreateClasses() As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    Set sc = $$$OK
    Try {
        For name = "BHUnit.Thing", "BHUnit.Plain", "BHUnit.Tracked" {
            Set def = ##class(%Dictionary.ClassDefinition).%New(name)
            Set def.Super = "%Persistent"
            Set property = ##class(%Dictionary.PropertyDefinition).%New()
            Set property.Name = "Kind", property.Type = "%String"
            Do def.Properties.Insert(property)
            If name = "BHUnit.Thing" {
                Set index = ##class(%Dictionary.IndexDefinition).%New()
                Set index.Name = "KindIdx", index.Properties = "Kind", index.Type = "bitmap"
                Do def.Indices.Insert(index)
            }
            If name = "BHUnit.Tracked" {
                // records its changes in ^OBJ.DSTIME for IRIS BI
                Set parameter = ##class(%Dictionary.ParameterDefinition).%New()
                Set parameter.Name = "DSTIME", parameter.Default = "AUTO"
                Do def.Parameters.Insert(parameter)
            }
            $$$ThrowOnError(def.%Save())
        }
        // keeps its stream in the shared ^CacheStream, like %Net.MIMESerialPart
        Set def = ##class(%Dictionary.ClassDefinition).%New("BHUnit.Attachment")
        Set def.Super = "%Persistent"
        Set property = ##class(%Dictionary.PropertyDefinition).%New()
        Set property.Name = "Body", property.Type = "%Stream.GlobalCharacter"
        Do def.Properties.Insert(property)
        Set storage = ##class(%Dictionary.StorageDefinition).%New()
        Set storage.Name = "Default", storage.Type = "%Storage.Persistent", storage.StreamLocation = "^CacheStream"
        Do def.Storages.Insert(storage)
        $$$ThrowOnError(def.%Save())
        $$$ThrowOnError($system.OBJ.Compile("BHUnit.Thing,BHUnit.Plain,BHUnit.Tracked,BHUnit.Attachment", "ck-d"))
        // about 1 MB through the class and 1 MB standalone, both in ^CacheStream. Random text:
        // global streams are compressed, so repeated characters would take almost nothing
        Set attachment = $classmethod("BHUnit.Attachment", "%New")
        Set stream = ##class(%Stream.GlobalCharacter).%New()
        For i = 1:1:32 {
            Do attachment.Body.Write($system.Encryption.Base64Encode($system.Encryption.GenCryptRand(24000), 1))
            Do stream.Write($system.Encryption.Base64Encode($system.Encryption.GenCryptRand(24000), 1))
        }
        $$$ThrowOnError(attachment.%Save())
        $$$ThrowOnError(stream.%Save())
        // small ones, more than the Streams card lists
        For i = 1:1:21 {
            Set stream = ##class(%Stream.GlobalCharacter).%New()
            Do stream.Write("small "_i)
            $$$ThrowOnError(stream.%Save())
        }
        // an older stream class: its size is in ^CacheStream(id, 0), not in the top node
        Set stream = ##class(%Library.GlobalCharacterStream).%New()
        Do stream.Write("legacy stream")
        $$$ThrowOnError(stream.%Save())
        // ^OBJ.DSTIME: one insert (3), one update (1) and one delete (2) pending, no cube
        For i = 1:1:3 {
            $$$ThrowOnError($classmethod("BHUnit.Tracked", "%New").%Save())
        }
        Set tracked = $classmethod("BHUnit.Tracked", "%OpenId", 1)
        Set tracked.Kind = "changed"
        $$$ThrowOnError(tracked.%Save())
        $$$ThrowOnError($classmethod("BHUnit.Tracked", "%DeleteId", 2))
        // left behind by a class that no longer exists
        Set ^OBJ.DSTIME("BHUnit.Gone", 0, 1) = 1, ^OBJ.DSTIME("BHUnit.Gone", 0, 2) = 0
        // through the subscript level mapping: lands in the second database
        For i = 1:1:4 {
            Set ^OBJ.DSTIME("BHUnit.Mapped", 0, i) = 1
        }
        For i = 1:1:200 {
            Set plain = $classmethod("BHUnit.Plain", "%New")
            Set plain.Kind = "k"_(i # 4)
            $$$ThrowOnError(plain.%Save())
        }
        For i = 1:1:50 {
            $$$ThrowOnError($classmethod("BHUnit.Plain", "%DeleteId", i))
        }
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit:$$$ISERR(sc) sc
    Quit ..AddThings(300)
}

Method AddThings(count As %Integer) As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = ..#NAMESPACE
    For i = 1:1:count {
        Set thing = $classmethod("BHUnit.Thing", "%New")
        Set thing.Kind = "k"_(i # 5)
        Set sc = thing.%Save()
        Return:$$$ISERR(sc) sc
    }
    Quit $$$OK
}

Method CreateNamespace() As %Status [ Private ]
{
    Do ..DropNamespace()
    New $Namespace
    Set $Namespace = "%SYS"
    Set sc = $$$OK
    Try {
        For db = ..#DATADB, ..#MAPDB {
            Set dir = ##class(%File).NormalizeDirectory($zconvert(db, "L"), $system.Util.ManagerDirectory())
            $$$ThrowOnError(##class(%File).CreateDirectoryChain(dir) || $$$ERROR($$$GeneralError, "Cannot create "_dir))
            $$$ThrowOnError(##class(SYS.Database).CreateDatabase(dir))
            Kill props
            Set props("Directory") = dir
            $$$ThrowOnError(##class(Config.Databases).Create(db, .props))
        }
        Kill props
        Set props("Globals") = ..#DATADB
        Set props("Routines") = ..#DATADB
        $$$ThrowOnError(##class(Config.Namespaces).Create(..#NAMESPACE, .props))
        Kill props
        Set props("Database") = ..#MAPDB
        $$$ThrowOnError(##class(Config.MapGlobals).Create(..#NAMESPACE, "BHUnitMapped", .props))
        $$$ThrowOnError(##class(Config.MapGlobals).Create(..#NAMESPACE, "BHUnitSplit(""B"")", .props))
        // one class's IRIS BI changes in the second database, as HealthShare does with HSAUDIT
        $$$ThrowOnError(##class(Config.MapGlobals).Create(..#NAMESPACE, "OBJ.DSTIME(""BHUnit.Mapped"")", .props))
        // a mapping to a database that cannot be scanned (0.26.0 and before failed the snapshot on it)
        Kill props
        Set props("Directory") = ##class(%File).NormalizeDirectory("bhunitgone", $system.Util.ManagerDirectory())
        $$$ThrowOnError(##class(Config.Databases).Create(..#GONEDB, .props))
        Kill props
        Set props("Database") = ..#GONEDB
        $$$ThrowOnError(##class(Config.MapGlobals).Create(..#NAMESPACE, "BHUnitGone", .props))
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Quit sc
}

Method DropNamespace() As %Status [ Private ]
{
    New $Namespace
    Set $Namespace = "%SYS"
    If ##class(Config.Namespaces).Exists(..#NAMESPACE) {
        Do ##class(Config.MapGlobals).Delete(..#NAMESPACE, "BHUnitGone")
        Do ##class(Config.MapGlobals).Delete(..#NAMESPACE, "OBJ.DSTIME(""BHUnit.Mapped"")")
        Do ##class(Config.MapGlobals).Delete(..#NAMESPACE, "BHUnitSplit(""B"")")
        Do ##class(Config.MapGlobals).Delete(..#NAMESPACE, "BHUnitMapped")
        Do ##class(Config.Namespaces).Delete(..#NAMESPACE)
    }
    For db = ..#DATADB, ..#MAPDB {
        Continue:'##class(Config.Databases).Get(db, .props)
        Set dir = props("Directory")
        Do ##class(Config.Databases).Delete(db)
        Do ##class(SYS.Database).DismountDatabase(dir)
        Do ##class(SYS.Database).DeleteDatabase(dir)
        Do ##class(%File).RemoveDirectoryTree(dir)
    }
    Do:##class(Config.Databases).Exists(..#GONEDB) ##class(Config.Databases).Delete(..#GONEDB)
    Quit $$$OK
}

}
