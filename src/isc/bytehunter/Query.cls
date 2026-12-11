/// Read access to snapshots as dynamic objects, shared by the REST API and the terminal report.
/// Unless stated otherwise sizes are in MB and system databases are left out when
/// <var>includeSystem</var> is false.
/// <var>hide</var> is a $list of categories (see isc.bytehunter.Categorizer) whose globals and
/// classes are left out, for example $lb("Interoperability", "HealthShare"). Database file sizes
/// and free space are physical and never filtered.
Class isc.bytehunter.Query
{

/// Number of globals returned by Namespace() and Compare()
Parameter TOPGLOBALS = 50;

ClassMethod Snapshots() As %DynamicArray
{
    // once for the list, not once per snapshot: it takes the scan lock every time
    Do ##class(isc.bytehunter.Collector).MarkDeadScans()
    Set result = []
    Set rs = ..Exec("SELECT ID FROM isc_bytehunter_data.Snapshot ORDER BY StartTime DESC, ID DESC")
    While rs.%Next() {
        Do result.%Push(..Snapshot(rs.ID, 0))
    }
    Quit result
}

/// Space byte-hunter's own tables take, and an estimate per snapshot: each table's allocated
/// space (data and index globals, measured now in fast mode) shared out by the snapshot's rows.
/// Not the instance totals a snapshot records, which describe the databases at scan time.
ClassMethod SnapshotSizes() As %DynamicObject
{
    Set result = {"databases": [], "totalMB": 0, "snapshots": []}
    Set tables = "Snapshot," _ ##class(isc.bytehunter.data.Snapshot).#DETAILTABLES
    For i = 1:1:$length(tables, ",") {
        Set table = $piece(tables, ",", i)
        Set storage = ##class(%Dictionary.CompiledStorage).%OpenId("isc.bytehunter.data."_table_"||Default")
        Continue:'$isobject(storage)
        For location = storage.DataLocation, storage.IndexLocation {
            Set global = ##class(isc.bytehunter.collect.Classes).GlobalName(location)
            Continue:global=""
            Set dir = ##class(isc.bytehunter.collect.Namespaces).Resolve($namespace, global)
            If dir'="" {
                Set globals(table, global) = dir, dirs(dir) = ""
            }
        }
    }
    // one size query per database for all of byte-hunter's globals
    Do ##class(isc.bytehunter.collect.Databases).Directories(, .names)
    Set dir = ""
    For {
        Set dir = $order(dirs(dir))
        Quit:dir=""
        Do result.databases.%Push($get(names(##class(isc.bytehunter.collect.Namespaces).DirectoryKey(dir)), dir))
        Kill found
        Do ##class(isc.bytehunter.collect.Globals).Collect(dir, "fast", .found, "isc.bytehu*")
        Merge sizes(dir) = found
    }

    Set table = ""
    For {
        Set table = $order(globals(table))
        Quit:table=""
        Set mb = 0, global = ""
        For {
            Set global = $order(globals(table, global), 1, dir)
            Quit:global=""
            Set mb = mb + $listget($get(sizes(dir, global)), 1)
        }
        Set result.totalMB = result.totalMB + mb
        Set column = $select(table="Snapshot": "ID", 1: "Snapshot")
        Set rs = ..Exec("SELECT "_column_" As Snapshot, COUNT(*) As N FROM isc_bytehunter_data."_table_" GROUP BY "_column)
        Set rows = 0
        Kill counts
        While rs.%Next() {
            Set counts(rs.Snapshot) = rs.N, rows = rows + rs.N
        }
        Continue:'rows
        Set id = ""
        For {
            Set id = $order(counts(id), 1, n)
            Quit:id=""
            Set perSnapshot(id) = $get(perSnapshot(id)) + (mb * n / rows)
        }
    }
    Set id = ""
    For {
        Set id = $order(perSnapshot(id), 1, mb)
        Quit:id=""
        // detail rows of deleted snapshots are not listed
        If '##class(isc.bytehunter.data.Snapshot).%ExistsId(id) {
            Continue
        }
        Do result.snapshots.%Push({"id": (id), "sizeMB": (mb)})
    }
    Quit result
}

/// <var>markDead</var> = 0 when the caller already ran MarkDeadScans
ClassMethod Snapshot(id As %String, markDead As %Boolean = 1) As %DynamicObject
{
    Do:markDead ##class(isc.bytehunter.Collector).MarkDeadScans()
    Set snapshot = ##class(isc.bytehunter.data.Snapshot).%OpenId(id)
    Quit:'$isobject(snapshot) ""
    Set result = {
        "id": (snapshot.%Id()),
        "startTime": (snapshot.StartTime),
        "endTime": (snapshot.EndTime),
        "status": (snapshot.Status),
        "mode": (snapshot.Mode),
        "progress": (snapshot.Progress),
        "progressText": (snapshot.ProgressText),
        "message": (snapshot.Message),
        "host": (snapshot.Host),
        "instance": (snapshot.Instance),
        "version": (snapshot.IRISVersion),
        "databaseCount": (snapshot.DatabaseCount),
        "namespaceCount": (snapshot.NamespaceCount),
        "totalFileMB": (snapshot.TotalFileMB),
        "totalFreeMB": (snapshot.TotalFreeMB),
        "totalAllocatedMB": (snapshot.TotalAllocatedMB)
    }
    Quit result
}

/// Physical database statistics, with the namespaces that use each database
ClassMethod Databases(id As %String) As %DynamicArray
{
    Set rs = ..Exec("SELECT Database, Namespace FROM isc_bytehunter_data.NamespaceDatabase WHERE Snapshot = ? ORDER BY Database, Namespace", id)
    While rs.%Next() {
        Set users(rs.Database) = $get(users(rs.Database)) _ $listbuild(rs.Namespace)
    }
    Set result = []
    Set rs = ..Exec("SELECT * FROM isc_bytehunter_data.DatabaseStat WHERE Snapshot = ? ORDER BY SizeMB DESC, Name", id)
    While rs.%Next() {
        Set namespaces = []
        Set ptr = 0, list = $get(users(rs.Name))
        While $listnext(list, ptr, ns) {
            Do namespaces.%Push(ns)
        }
        Do result.%Push({
            "name": (rs.Name),
            "directory": (rs.Directory),
            "sizeMB": (rs.SizeMB),
            "maxSizeMB": (rs.MaxSizeMB),
            "freeMB": (rs.FreeMB),
            "expansionMB": (rs.ExpansionMB),
            "blockSize": (rs.BlockSize),
            "allocatedMB": (rs.AllocatedMB),
            "usedMB": (rs.UsedMB),
            "globalCount": (rs.GlobalCount),
            "mounted": (''rs.Mounted),
            "readOnly": (''rs.ReadOnly),
            "isSystem": (''rs.IsSystem),
            "isRemote": (''rs.IsRemote),
            "error": (rs.Error),
            "streamFolder": (rs.StreamFolder),
            "streamMB": (rs.StreamMB),
            "streamFiles": (rs.StreamFiles),
            "namespaces": (namespaces)
        })
    }
    Quit result
}

/// Per namespace totals. Databases shared by several namespaces count in each of them.
/// <b>systemNamespace</b> is true when the namespace's own default globals database is a system
/// database (%SYS, HSLIB, HSSYS, ...). Mapped databases do not count: on HealthShare installations
/// application databases such as HSAUDIT or TOOLS are mapped into nearly every namespace.
/// <b>hiddenGlobalCount</b> and <b>hiddenMB</b> are what <var>hide</var> left out.
ClassMethod Namespaces(id As %String, includeSystem As %Boolean = 0, hide As %List = "") As %DynamicArray
{
    Set rs = ..Exec("SELECT %EXACT(Namespace) As Namespace, Roles, IsSystem FROM isc_bytehunter_data.NamespaceDatabase WHERE Snapshot = ?", id)
    While rs.%Next() {
        If $listfind($listfromstring(rs.Roles), "globals") {
            Set systemNamespace(rs.Namespace) = ''rs.IsSystem
        }
    }
    Do ..HiddenTotals(id, includeSystem, hide, "", .hidden)

    Set rs = ..Exec("SELECT %EXACT(Namespace) As Namespace, COUNT(*) As Databases, SUM(GlobalCount) As Globals, SUM(AllocatedMB) As AllocatedMB, SUM(UsedMB) As UsedMB"
        _ " FROM isc_bytehunter_data.NamespaceDatabase WHERE Snapshot = ?"_..SystemFilter(includeSystem)
        _ " GROUP BY %EXACT(Namespace)", id)
    While rs.%Next() {
        Set gone = $get(hidden(rs.Namespace), $listbuild(0, 0, 0))
        Set row = {
            "namespace": (rs.Namespace),
            "databaseCount": (rs.Databases),
            "globalCount": (rs.Globals - $list(gone, 1)),
            "allocatedMB": (rs.AllocatedMB - $list(gone, 2)),
            "usedMB": ($select(rs.UsedMB="": "", 1: rs.UsedMB - $list(gone, 3))),
            "systemNamespace": (+$get(systemNamespace(rs.Namespace))),
            "hiddenGlobalCount": (+$list(gone, 1)),
            "hiddenMB": (+$list(gone, 2))
        }
        Set sorted(-row.allocatedMB, rs.Namespace) = row
    }
    Quit ..SortedArray(.sorted)
}

/// Detail of one namespace: databases, categories, classes and the largest globals.
/// <var>top</var> limits the classes and globals, 0 = all of them.
ClassMethod Namespace(id As %String, namespace As %String, includeSystem As %Boolean = 0, top As %Integer = {..#TOPGLOBALS}, hide As %List = "") As %DynamicObject
{
    Set filter = ..SystemFilter(includeSystem) _ ..HideFilter(hide)
    Set result = {"namespace": (namespace), "databases": [], "categories": [], "classes": [], "globals": []}

    // number of namespaces per database, to flag shared databases
    Set rs = ..Exec("SELECT %EXACT(Database) As Database, COUNT(*) As Users FROM isc_bytehunter_data.NamespaceDatabase WHERE Snapshot = ? GROUP BY %EXACT(Database)", id)
    While rs.%Next() {
        Set users(rs.Database) = rs.Users
    }
    Do ..HiddenTotals(id, includeSystem, hide, namespace, .hidden)
    Set rs = ..Exec("SELECT n.Database, n.Roles, n.IsSystem, n.GlobalCount, n.AllocatedMB, n.UsedMB, d.SizeMB, d.FreeMB, d.Error"
        _ " FROM isc_bytehunter_data.NamespaceDatabase n LEFT JOIN isc_bytehunter_data.DatabaseStat d ON d.Snapshot = n.Snapshot AND d.Name = n.Database"
        _ " WHERE n.Snapshot = ? AND n.Namespace = ?"_$replace(..SystemFilter(includeSystem), "IsSystem", "n.IsSystem"), id, namespace)
    While rs.%Next() {
        // what the namespace sees of the database after hiding; file size and free space stay physical
        Set gone = $get(hidden(rs.Database), $listbuild(0, 0, 0))
        Set row = {
            "name": (rs.Database),
            "roles": (rs.Roles),
            "isSystem": (''rs.IsSystem),
            "globalCount": (rs.GlobalCount - $list(gone, 1)),
            "allocatedMB": (rs.AllocatedMB - $list(gone, 2)),
            "usedMB": ($select(rs.UsedMB="": "", 1: rs.UsedMB - $list(gone, 3))),
            "sizeMB": (rs.SizeMB),
            "freeMB": (rs.FreeMB),
            "error": (rs.Error),
            "sharedWith": ($get(users(rs.Database), 1) - 1)
        }
        Set sorted(-row.allocatedMB, rs.Database) = row
    }
    Set result.databases = ..SortedArray(.sorted)

    Set rs = ..Exec("SELECT %EXACT(Category) As Category, COUNT(*) As Globals, SUM(AllocatedMB) As AllocatedMB, SUM(UsedMB) As UsedMB"
        _ " FROM "_..Globals()_" WHERE Snapshot = ? AND Namespace = ?"_filter
        _ " GROUP BY %EXACT(Category) ORDER BY SUM(AllocatedMB) DESC", id, namespace)
    While rs.%Next() {
        Do result.categories.%Push({"category": (rs.Category), "globalCount": (rs.Globals), "allocatedMB": (+rs.AllocatedMB), "usedMB": (rs.UsedMB)})
    }

    Set rs = ..Exec("SELECT "_..Top(top)_"%EXACT(ClassName) As ClassName, MAX(%EXACT(Category)) As Category, COUNT(*) As Globals, SUM(AllocatedMB) As AllocatedMB, SUM(UsedMB) As UsedMB"
        _ " FROM "_..Globals()_" WHERE Snapshot = ? AND Namespace = ? AND ClassName IS NOT NULL"_..NotSharedStream()_filter
        _ " GROUP BY %EXACT(ClassName) ORDER BY SUM(AllocatedMB) DESC", id, namespace)
    While rs.%Next() {
        Do result.classes.%Push({"className": (rs.ClassName), "category": (rs.Category), "globalCount": (rs.Globals), "allocatedMB": (+rs.AllocatedMB), "usedMB": (rs.UsedMB)})
    }

    Set rs = ..Exec("SELECT "_..Top(top)_"* FROM "_..Globals()_" WHERE Snapshot = ? AND Namespace = ?"_filter
        _ " ORDER BY AllocatedMB DESC, GlobalName", id, namespace)
    While rs.%Next() {
        Do result.globals.%Push(..GlobalRow(rs))
    }
    Quit result
}

/// Hierarchy for a treemap: namespace > database > category > global
ClassMethod Tree(id As %String, namespace As %String, includeSystem As %Boolean = 0, hide As %List = "") As %DynamicObject
{
    Set root = {"name": (namespace), "children": []}
    Set rs = ..Exec("SELECT Database, Category, GlobalName, AllocatedMB, ClassName FROM "_..Globals()
        _ " WHERE Snapshot = ? AND Namespace = ?"_..SystemFilter(includeSystem)_..HideFilter(hide)
        _ " ORDER BY Database, Category, AllocatedMB DESC", id, namespace)
    Set lastDb = "", lastCategory = ""
    While rs.%Next() {
        If rs.Database '= lastDb {
            Set dbNode = {"name": (rs.Database), "children": []}
            Do root.children.%Push(dbNode)
            Set lastDb = rs.Database, lastCategory = ""
        }
        If rs.Category '= lastCategory {
            Set categoryNode = {"name": (rs.Category), "children": []}
            Do dbNode.children.%Push(categoryNode)
            Set lastCategory = rs.Category
        }
        Set node = {"name": ("^"_rs.GlobalName), "value": (+rs.AllocatedMB), "className": (rs.ClassName)}
        If ##class(isc.bytehunter.collect.Classes).IsSharedStream(rs.GlobalName) {
            Set node.className = "", node.sharedStream = 1
        }
        Do categoryNode.children.%Push(node)
    }
    Quit root
}

/// Growth between two snapshots per database and for the globals that changed most.
/// <var>hide</var> only applies to the globals: the database rows are physical sizes.
ClassMethod Compare(fromId As %String, toId As %String, top As %Integer = {..#TOPGLOBALS}, hide As %List = "") As %DynamicObject
{
    Set result = {"from": (..Snapshot(fromId)), "to": (..Snapshot(toId)), "databases": [], "globals": []}

    Set rs = ..Exec("SELECT Name, SizeMB, AllocatedMB, IsSystem, Snapshot FROM isc_bytehunter_data.DatabaseStat WHERE Snapshot = ? OR Snapshot = ?", fromId, toId)
    While rs.%Next() {
        Set side = $select(rs.Snapshot=fromId: 1, 1: 2)
        Set dbs(rs.Name, side) = $listbuild(+rs.SizeMB, +rs.AllocatedMB)
        Set isSystem(rs.Name) = ''rs.IsSystem
    }
    Do:hide'="" ..HiddenGlobals(fromId, toId, hide, .hidden)
    Set name = ""
    For {
        Set name = $order(dbs(name))
        Quit:name=""
        Set from = $get(dbs(name, 1), $listbuild(0, 0)), to = $get(dbs(name, 2), $listbuild(0, 0))
        Set delta = $list(to, 2) - $list(from, 2)
        Set sorted(-$zabs(delta), name) = ""
        Set rows(name) = {
            "name": (name),
            "fromSizeMB": ($list(from, 1)), "toSizeMB": ($list(to, 1)), "deltaSizeMB": ($list(to, 1) - $list(from, 1)),
            "fromAllocatedMB": ($list(from, 2)), "toAllocatedMB": ($list(to, 2)), "deltaAllocatedMB": (delta),
            "added": ('$data(dbs(name, 1))), "removed": ('$data(dbs(name, 2)))
        }
    }
    Set key = ""
    For {
        Set key = $order(sorted(key))
        Quit:key=""
        Set name = ""
        For {
            Set name = $order(sorted(key, name))
            Quit:name=""
            Do result.databases.%Push(rows(name))
        }
    }

    // full outer join of the globals of both snapshots
    Set rs = ..Exec("SELECT Database, Name, AllocatedMB, Snapshot FROM isc_bytehunter_data.GlobalStat WHERE Snapshot = ? OR Snapshot = ?", fromId, toId)
    While rs.%Next() {
        Set side = $select(rs.Snapshot=fromId: 1, 1: 2)
        Set globals(rs.Database, rs.Name, side) = +rs.AllocatedMB
    }
    Kill sorted
    Set db = ""
    For {
        Set db = $order(globals(db))
        Quit:db=""
        Set name = ""
        For {
            Set name = $order(globals(db, name))
            Quit:name=""
            Set delta = $get(globals(db, name, 2)) - $get(globals(db, name, 1))
            Continue:delta=0
            If hide '= "" {
                // a global no namespace sees goes by its name
                Set:('$data(hidden(db, name))) hidden(db, name) = ''$listfind(hide, ##class(isc.bytehunter.Categorizer).Category(name, "", $get(isSystem(db))))
                Continue:(hidden(db, name))
            }
            Set sorted(-$zabs(delta), db, name) = ""
        }
    }
    Set key = "", count = 0
    For {
        Set key = $order(sorted(key))
        If (key="") || (count>=top) {
            Quit
        }
        Set db = ""
        For {
            Set db = $order(sorted(key, db))
            If (db="") || (count>=top) {
                Quit
            }
            Set name = ""
            For {
                Set name = $order(sorted(key, db, name))
                If (name="") || (count>=top) {
                    Quit
                }
                Set count = count + 1
                Do result.globals.%Push({
                    "database": (db), "global": (name),
                    "fromMB": (+$get(globals(db, name, 1))), "toMB": (+$get(globals(db, name, 2))),
                    "deltaMB": ($get(globals(db, name, 2)) - $get(globals(db, name, 1))),
                    "added": ('$data(globals(db, name, 1))), "removed": ('$data(globals(db, name, 2)))
                })
            }
        }
    }
    Quit result
}

/// Class growth in a namespace between two snapshots, with a size trend over the
/// completed snapshots in between. Pass <var>fromId</var> or <var>days</var>: the start is then
/// the oldest completed snapshot at most that many days before <var>toId</var> (0 = all).
ClassMethod ClassGrowth(toId As %String, namespace As %String, fromId As %String = "", days As %Integer = 30, includeSystem As %Boolean = 0, top As %Integer = {..#TOPGLOBALS}, hide As %List = "") As %DynamicObject
{
    Set:fromId="" fromId = ..SnapshotBefore(toId, days)
    Set from = ##class(isc.bytehunter.data.Snapshot).%OpenId(fromId)
    Set to = ##class(isc.bytehunter.data.Snapshot).%OpenId(toId)
    Set result = {"namespace": (namespace), "from": (..Snapshot(fromId)), "to": (..Snapshot(toId)), "days": 0, "snapshots": [], "classes": []}
    Quit:'$isobject(from)||'$isobject(to) result

    Set rs = ..Exec("SELECT c.Snapshot, c.ClassName, c.Category, c.IsSystem, c.AllocatedMB, c.ObjectCount, c.CountMethod"
        _ " FROM isc_bytehunter_data.ClassStat c WHERE c.Namespace = ? AND c.Snapshot->Status = 'completed'"
        _ " AND c.Snapshot->StartTime >= ? AND c.Snapshot->StartTime <= ?", namespace, from.StartTime, to.StartTime)
    While rs.%Next() {
        Set rows(rs.Snapshot, rs.ClassName) = $listbuild(+rs.AllocatedMB, rs.ObjectCount, rs.Category, rs.IsSystem, rs.CountMethod)
    }

    // completed snapshots in the period that have class data (older snapshots predate it), in time order
    Set rs = ..Exec("SELECT ID, StartTime FROM isc_bytehunter_data.Snapshot WHERE Status = 'completed' AND StartTime >= ? AND StartTime <= ? ORDER BY StartTime, ID", from.StartTime, to.StartTime)
    Set points = 0, firstTime = "", lastTime = ""
    While rs.%Next() {
        // snapshots in the same second as the ends: order by ID
        If (rs.StartTime=from.StartTime) && (rs.ID<fromId) {
            Continue
        }
        If (rs.StartTime=to.StartTime) && (rs.ID>toId) {
            Continue
        }
        Continue:'$data(rows(rs.ID))
        Set points = points + 1
        Set:firstTime="" firstTime = rs.StartTime
        Set lastTime = rs.StartTime
        Do result.snapshots.%Push({"id": (rs.ID), "startTime": (rs.StartTime)})
        Set class = ""
        For {
            Set class = $order(rows(rs.ID, class), 1, row)
            Quit:class=""
            Set size(class, points) = $list(row, 1)
            Set:$list(row, 2)'="" objects(class, points) = +$list(row, 2)
            // category, system flag and count method as of the latest snapshot that has the class
            Set info(class) = $listbuild($list(row, 3), $list(row, 4), $list(row, 5))
        }
    }
    Quit:points=0 result
    Set result.days = $fnumber(..Days(firstTime, lastTime), "", 2)

    Set last = points, class = ""
    For {
        Set class = $order(info(class), 1, details)
        Quit:class=""
        If $list(details, 2) && 'includeSystem {
            Continue
        }
        If (hide'="") && $listfind(hide, $list(details, 1)) {
            Continue
        }
        Set fromMB = +$get(size(class, 1)), toMB = +$get(size(class, last))
        // rank by change when there is a period, then by size (also breaks ties when nothing changed)
        Set sorted($select(points>1: -$zabs(toMB - fromMB), 1: 0), -toMB, class) = ""
    }

    // sorted(change rank, size rank, class); nested $order because indirection cannot see private variables
    Set changeKey = "", count = 0
    For {
        Set changeKey = $order(sorted(changeKey))
        If (changeKey="") || (count>=top) {
            Quit
        }
        Set sizeKey = ""
        For {
            Set sizeKey = $order(sorted(changeKey, sizeKey))
            If (sizeKey="") || (count>=top) {
                Quit
            }
            Set class = ""
            For {
                Set class = $order(sorted(changeKey, sizeKey, class))
                If (class="") || (count>=top) {
                    Quit
                }
                Do ..ClassGrowthRow(result, class, .info, .size, .objects, points)
                Set count = count + 1
            }
        }
    }
    Quit result
}

/// One row of ClassGrowth: first and last of the <var>points</var> snapshots, and the trend in between
ClassMethod ClassGrowthRow(result As %DynamicObject, class As %String, ByRef info, ByRef size, ByRef objects, points As %Integer) [ Private ]
{
    Set last = points
    Set details = info(class)
    Set fromMB = +$get(size(class, 1)), toMB = +$get(size(class, last))
    Set toObjects = $get(objects(class, last)), fromObjects = $get(objects(class, 1))
    Set trend = []
    For point = 1:1:points {
        Do trend.%Push($get(size(class, point)), $select($data(size(class, point)): "number", 1: "null"))
    }
    Set row = {
        "className": (class),
        "category": ($list(details, 1)),
        "sizeMB": (toMB),
        "fromMB": (fromMB),
        "deltaMB": (toMB - fromMB),
        "mbPerDay": ($select(result.days>0: $fnumber((toMB - fromMB) / result.days, "", 3), 1: "")),
        "objects": (toObjects),
        "fromObjects": (fromObjects),
        "deltaObjects": ($select((toObjects'="")&&(fromObjects'=""): toObjects - fromObjects, 1: "")),
        "countMethod": ($list(details, 3)),
        "bytesPerObject": (..BytesPerObject(toMB, toObjects, $list(details, 3))),
        "trend": (trend)
    }
    Do result.classes.%Push(row)
}

/// Size and object count of one class in every completed snapshot
ClassMethod ClassHistory(namespace As %String, className As %String) As %DynamicObject
{
    Set result = {"namespace": (namespace), "className": (className), "history": []}
    Set rs = ..Exec("SELECT c.Snapshot, c.Snapshot->StartTime As StartTime, c.Category, c.GlobalCount, c.AllocatedMB, c.UsedMB, c.ObjectCount, c.CountMethod"
        _ " FROM isc_bytehunter_data.ClassStat c WHERE c.Namespace = ? AND c.ClassName = ? AND c.Snapshot->Status = 'completed'"
        _ " ORDER BY c.Snapshot->StartTime, c.Snapshot", namespace, className)
    While rs.%Next() {
        Set result.category = rs.Category
        Do result.history.%Push({
            "snapshotId": (rs.Snapshot),
            "startTime": (rs.StartTime),
            "globalCount": (+rs.GlobalCount),
            "allocatedMB": (+rs.AllocatedMB),
            "usedMB": (rs.UsedMB),
            "objects": (rs.ObjectCount),
            "countMethod": (rs.CountMethod),
            "bytesPerObject": (..BytesPerObject(rs.AllocatedMB, rs.ObjectCount, rs.CountMethod))
        })
    }
    Quit result
}

/// Oldest completed snapshot at most <var>days</var> days before <var>snapshotId</var>, 0 = the oldest one
ClassMethod SnapshotBefore(snapshotId As %String, days As %Integer) As %String
{
    Set snapshot = ##class(isc.bytehunter.data.Snapshot).%OpenId(snapshotId)
    Quit:'$isobject(snapshot) ""
    Set start = $select(days>0: $zdatetime($zdatetimeh(snapshot.StartTime, 3) - days _ "," _ $piece($zdatetimeh(snapshot.StartTime, 3), ",", 2), 3), 1: "1840-12-31 00:00:00")
    Set rs = ..Exec("SELECT TOP 1 ID FROM isc_bytehunter_data.Snapshot WHERE Status = 'completed' AND StartTime >= ? AND StartTime <= ? ORDER BY StartTime, ID", start, snapshot.StartTime)
    Quit $select(rs.%Next(): rs.ID, 1: snapshotId)
}

ClassMethod Days(fromTime As %TimeStamp, toTime As %TimeStamp) As %Numeric [ Private ]
{
    Set from = $zdatetimeh(fromTime, 3), to = $zdatetimeh(toTime, 3)
    Quit ($piece(to, ",") - $piece(from, ",")) + (($piece(to, ",", 2) - $piece(from, ",", 2)) / 86400)
}

/// Only for exact counts: dividing by IDs issued would understate it whenever objects were deleted
ClassMethod BytesPerObject(mb As %Numeric, objects As %Integer, method As %String) As %String [ Private ]
{
    Quit:(+objects=0)||(mb="")||(method'="exact") ""
    Quit (mb * 1048576 / objects) \ 1
}

/// sharedStream: views show "shared stream storage" instead of the class, which snapshots
/// taken before 0.6.1 still record as its owner
ClassMethod GlobalRow(rs As %SQL.StatementResult) As %DynamicObject [ Private ]
{
    Quit {
        "global": (rs.GlobalName),
        "database": (rs.Database),
        "allocatedMB": (+rs.AllocatedMB),
        "usedMB": (rs.UsedMB),
        "className": (rs.ClassName),
        "classCount": (+rs.ClassCount),
        "category": (rs.Category),
        "isSystem": (''rs.IsSystem),
        "subscriptMapped": (''rs.SubscriptMapped),
        "sharedStream": (##class(isc.bytehunter.collect.Classes).IsSharedStream(rs.GlobalName))
    }
}

/// SQL condition leaving out the shared stream globals, which belong to no single class
ClassMethod NotSharedStream() As %String [ Private ]
{
    Set list = $zstrip(##class(isc.bytehunter.collect.Classes).#SHAREDSTREAMS, "<>", ",")
    Quit " AND GlobalName NOT IN ('"_$replace(list, ",", "','")_"')"
}

/// The globals each namespace sees, as a table for a FROM clause, with the columns of
/// NamespaceGlobal: its own NamespaceGlobal rows, plus the SharedGlobal rows of the variant it sees of
/// each system database (since 0.5.0, see isc.bytehunter.Collector.ShareDatabase). Snapshots taken
/// before 0.5.0 have no SharedVariant in NamespaceDatabase, so they read exactly as before.
/// A subquery rather than an SQL view: a view is revalidated whenever one of its tables is
/// recompiled, and a changed table then breaks the compile of an upgrade.
ClassMethod Globals() As %String [ Private ]
{
    Quit "(SELECT Snapshot, Namespace, Database, GlobalName, AllocatedMB, UsedMB, ClassName, ClassCount, Category, IsSystem, SubscriptMapped"
        _ " FROM isc_bytehunter_data.NamespaceGlobal"
        _ " UNION ALL"
        _ " SELECT nd.Snapshot, nd.Namespace, sg.Database, sg.GlobalName, sg.AllocatedMB, sg.UsedMB, sg.ClassName, sg.ClassCount, sg.Category, sg.IsSystem, sg.SubscriptMapped"
        _ " FROM isc_bytehunter_data.NamespaceDatabase nd INNER JOIN isc_bytehunter_data.SharedGlobal sg"
        _ " ON sg.Snapshot = nd.Snapshot AND sg.Database = nd.Database AND sg.Variant = nd.SharedVariant"
        _ " WHERE nd.SharedVariant > 0) g"
}

/// "TOP n " for a SELECT, "" for <var>top</var> = 0 (all rows)
ClassMethod Top(top As %Integer) As %String [ Private ]
{
    Quit $select(+top>0: "TOP "_(top\1)_" ", 1: "")
}

ClassMethod SystemFilter(includeSystem As %Boolean) As %String [ Private ]
{
    Quit $select(includeSystem: "", 1: " AND IsSystem = 0")
}

/// SQL condition leaving out the categories in <var>hide</var>; <var>keep</var> = 0 selects only those
ClassMethod HideFilter(hide As %List, keep As %Boolean = 1) As %String [ Private ]
{
    Quit:hide="" ""
    Set list = "", ptr = 0
    While $listnext(hide, ptr, category) {
        Set list = list _ $select(list="": "", 1: ",") _ "'" _ $replace(category, "'", "''") _ "'"
    }
    Quit $select(keep: " AND (Category IS NULL OR %EXACT(Category) NOT IN ("_list_"))", 1: " AND %EXACT(Category) IN ("_list_")")
}

/// Globals left out by <var>hide</var>: hidden(namespace) = $lb(globals, allocatedMB, usedMB),
/// or per database of <var>namespace</var> when given
ClassMethod HiddenTotals(id As %String, includeSystem As %Boolean, hide As %List, namespace As %String, Output hidden) [ Private ]
{
    Kill hidden
    Quit:hide=""
    Set group = $select(namespace="": "%EXACT(Namespace)", 1: "%EXACT(Database)")
    Set sql = "SELECT "_group_" As Name, COUNT(*) As Globals, SUM(AllocatedMB) As AllocatedMB, SUM(UsedMB) As UsedMB"
        _ " FROM "_..Globals()_" WHERE Snapshot = ?"_$select(namespace="": "", 1: " AND Namespace = ?")
        _ ..SystemFilter(includeSystem)_..HideFilter(hide, 0)_" GROUP BY "_group
    Set rs = $select(namespace="": ..Exec(sql, id), 1: ..Exec(sql, id, namespace))
    While rs.%Next() {
        Set hidden(rs.Name) = $listbuild(+rs.Globals, +rs.AllocatedMB, +rs.UsedMB)
    }
}

/// hidden(database, global) = 1 when a namespace sees the global in a category of <var>hide</var>
/// in either snapshot, 0 when the namespaces only see it in other categories
ClassMethod HiddenGlobals(fromId As %String, toId As %String, hide As %List, Output hidden) [ Private ]
{
    Kill hidden
    Set rs = ..Exec("SELECT DISTINCT Database, GlobalName, %EXACT(Category) As Category FROM "_..Globals()_" WHERE Snapshot = ? OR Snapshot = ?", fromId, toId)
    While rs.%Next() {
        If '$get(hidden(rs.Database, rs.GlobalName)) {
            Set hidden(rs.Database, rs.GlobalName) = ''$listfind(hide, rs.Category)
        }
    }
}

/// Array of the values of sorted(key1, key2), in key order
ClassMethod SortedArray(ByRef sorted) As %DynamicArray [ Private ]
{
    Set result = [], key = ""
    For {
        Set key = $order(sorted(key))
        Quit:key=""
        Set name = ""
        For {
            Set name = $order(sorted(key, name), 1, row)
            Quit:name=""
            Do result.%Push(row)
        }
    }
    Quit result
}

ClassMethod Exec(sql As %String, args...) As %SQL.StatementResult [ Private ]
{
    Quit ##class(isc.bytehunter.SQL).Exec(sql, args...)
}

}
