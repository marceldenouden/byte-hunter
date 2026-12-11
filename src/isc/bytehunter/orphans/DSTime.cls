/// Analyzer E: pending IRIS BI changes nothing will process. A class with DSTIME = "AUTO" records every
/// insert, update and delete in ^OBJ.DSTIME(class, version, id); synchronising a cube based on the class
/// processes and removes them (see isc.bytehunter.DSTime).
/// <ul>
/// <li><b>dstime-deleted-class:</b> entries of a class that no longer exists in any namespace that keeps
/// ^OBJ.DSTIME in that database. High confidence.</li>
/// <li><b>dstime-no-cube:</b> entries of a class no cube is based on, in any of those namespaces. Medium
/// confidence: a cube can still be added.</li>
/// </ul>
/// Counted in each database itself, not through a namespace: ^OBJ.DSTIME can be split over databases by a
/// subscript mapping, and each namespace then sees only part of it. A database is not judged when the cubes
/// of a namespace that shares it could not be read.
/// Age: not proven, and not needed: nothing processes these entries, however old they are; each change
/// to an object rewrites its entry, so entries carry no time. Size: an estimate, the class's share of the
/// entries times the space ^OBJ.DSTIME has in the database in the scan's snapshot.
Class isc.bytehunter.orphans.DSTime Extends isc.bytehunter.orphans.Analyzer
{

Parameter NAME = "dstime";

Parameter DELETABLE = "dstime-deleted-class,dstime-no-cube";


/// Entries between progress updates (and cancel checks)
Parameter BATCH = 100000;

Method Run() As %Status
{
    Set sc = $$$OK
    Try {
        Kill ^||bh.o
        Do ##class(isc.bytehunter.collect.Databases).Directories(.dirs, .names)
        $$$ThrowOnError(##class(isc.bytehunter.collect.Namespaces).List(.all))
        // where every namespace keeps ^OBJ.DSTIME: seen(namespace, directory key)
        Set ns = ""
        For {
            Set ns = $order(all(ns))
            Quit:ns=""
            Do ##class(isc.bytehunter.DSTime).Locations(ns, .dirs, .seen)
            Set key = ""
            For {
                Set key = $order(seen(ns, key))
                Quit:key=""
                Set sharing(key, ns) = ""
            }
        }
        Set judge = ..Namespaces(), key = "", (count, done) = 0, skipped = ""
        For {
            Set key = $order(sharing(key))
            Quit:key=""
            Set count = count + 1
        }
        For {
            Set key = $order(sharing(key))
            Quit:key=""
            Set done = done + 1, db = $get(names(key))
            If (db="") || ##class(isc.bytehunter.collect.Databases).IsSystem(db) {
                Continue
            }
            Set ref = "^|""^^" _ key _ """|OBJ.DSTIME"
            Continue:$data(@ref)<10
            Set ns = ..FirstJudged(.sharing, key, judge)
            Continue:ns=""
            Do ..Progress((done - 1) / count, "Reading the cubes of the namespaces that keep ^OBJ.DSTIME in "_db)
            Set why = ..ReadCubes(.sharing, key, .cubes, .cubesRead)
            If why '= "" {
                Set skipped = skipped _ $select(skipped="": "", 1: "; ") _ db _ " (" _ why _ ")"
                Continue
            }
            Do ..Progress((done - 1) / count, "Counting the pending changes in ^OBJ.DSTIME in "_db)
            Do ..Judge(.sharing, key, ns, db, ref, .cubes, (done - 1) / count)
        }
        Do:skipped'="" ..Note("^OBJ.DSTIME not judged in: "_skipped)
        Do ..Progress(1, "IRIS BI change log done")
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Kill ^||bh.o
    Quit sc
}

/// The first judged namespace that keeps ^OBJ.DSTIME in the database <var>key</var>, "" when none does
ClassMethod FirstJudged(ByRef sharing, key As %String, judge As %String) As %String [ Private ]
{
    Set ns = ""
    For {
        Set ns = $order(sharing(key, ns))
        Quit:ns=""
        Return:(judge="")||((","_judge_",")[(","_ns_",")) ns
    }
    Quit ""
}

/// Read the cubes of the namespaces sharing the database <var>key</var>, once per namespace. Returns why
/// they could not all be read, "" when they could.
ClassMethod ReadCubes(ByRef sharing, key As %String, ByRef cubes, ByRef cubesRead) As %String [ Private ]
{
    Set ns = ""
    For {
        Set ns = $order(sharing(key, ns))
        Quit:ns=""
        Set:'$data(cubesRead(ns)) cubesRead(ns) = ##class(isc.bytehunter.DSTime).Cubes(ns, .cubes)
        Return:cubesRead(ns)'="" "the cubes of "_ns_" could not be read: "_cubesRead(ns)
    }
    Quit ""
}

/// Count the entries per class in one database, and report the classes nothing processes
Method Judge(ByRef sharing, key As %String, ns As %String, db As %String, ref As %String, ByRef cubes, fraction As %Numeric) [ Private ]
{
    // the namespaces that keep their ^OBJ.DSTIME here, and the space it takes in the snapshot
    Set (namespaces, list, n) = "", other = ""
    For {
        Set other = $order(sharing(key, other))
        Quit:other=""
        Set namespaces = namespaces _ $listbuild(other), n = n + 1
        Set:n<=5 list = list _ $select(list="": "", 1: ", ") _ other
    }
    Set:n>5 list = list _ " and " _ (n - 5) _ " more"
    Set snapshot = ..Scanner.Scan.Snapshot, allocated = ""
    &sql(SELECT AllocatedMB INTO :allocated FROM isc_bytehunter_data.GlobalStat WHERE Snapshot = :snapshot AND Database = :db AND Name = 'OBJ.DSTIME')
    Set:SQLCODE'=0 allocated = ""

    // entries per class
    Set (total, seen) = 0, class = ""
    For {
        Set class = $order(@ref@(class))
        Quit:class=""
        Set entries = 0, version = ""
        For {
            Set version = $order(@ref@(class, version))
            Quit:version=""
            Set id = ""
            For {
                Set id = $order(@ref@(class, version, id))
                Quit:id=""
                Set entries = entries + 1, seen = seen + 1
                Do:(seen # ..#BATCH = 0) ..Progress(fraction, "Counting the pending changes in ^OBJ.DSTIME in "_db_": "_$fnumber(seen, ","))
            }
        }
        Set counts(class) = entries, total = total + entries
    }

    Set class = ""
    For {
        Set class = $order(counts(class), 1, entries)
        Quit:class=""
        Continue:'entries
        Set exists = ##class(isc.bytehunter.DSTime).ClassExists(class, namespaces), hasCube = 0, other = ""
        For {
            Set other = $order(sharing(key, other))
            If (other="") || hasCube {
                Quit
            }
            Set:$data(cubes(class, other)) hasCube = 1
        }
        If exists && hasCube {
            Continue
        }
        Set bytes = $select((allocated'="")&&total: allocated * 1048576 * entries / total \ 1, 1: "")
        Set ^||bh.o("cand", class, $name(^OBJ.DSTIME(class))) = bytes
        Set size = $select(bytes="": " No snapshot has the size of ^OBJ.DSTIME in "_db_" yet.",
            1: " Size: an estimate, its share of the "_$fnumber(total, ",")_" entries in "_db_" times the space ^OBJ.DSTIME has there in snapshot "_snapshot_".")
        If 'exists {
            Do ..AddFinding("dstime-deleted-class", ns, db, class, entries, 0, bytes, 0, "high",
                "Not about age: the class no longer exists, so nothing will process these entries",
                class _ " no longer exists in any namespace that keeps ^OBJ.DSTIME in " _ db _ " (" _ list _ "), so nothing will process its "
                _ $fnumber(entries, ",") _ " pending changes." _ size, class)
        } Else {
            Do ..AddFinding("dstime-no-cube", ns, db, class, entries, 0, bytes, 0, "medium",
                "Not about age: no cube processes these entries",
                class _ " records its inserts, updates and deletes here (DSTIME = AUTO), but no cube in the namespaces that keep ^OBJ.DSTIME in "
                _ db _ " (" _ list _ ") is based on it, so they wait for a cube that does not exist. A cube added later would process them;"
                _ " or the class no longer needs DSTIME." _ size, class)
        }
    }
}


/// Before deleting ^OBJ.DSTIME(class) in the finding's database: its entries are still there, no cube in a
/// namespace that keeps ^OBJ.DSTIME in that database is based on the class now, and for a deleted class,
/// the class has not come back
ClassMethod Verify(finding As isc.bytehunter.data.OrphanFinding, key As %String, bytes As %String, ByRef context, Output reason As %String) As %Boolean
{
    Set reason = "", class = $qsubscript(key, 1)
    Set dir = ..Directory(finding, .context)
    If dir = "" {
        Set reason = "database "_finding.Database_" not found"
        Quit 0
    }
    If '$data(@..Reference(dir)@(class)) {
        Set reason = "its entries are gone already"
        Quit 0
    }
    // the namespaces that keep ^OBJ.DSTIME in this database, and their cubes
    Set dirKey = ##class(isc.bytehunter.collect.Namespaces).DirectoryKey(dir)
    If '$data(context("seen")) {
        $$$ThrowOnError(##class(isc.bytehunter.collect.Namespaces).List(.all))
        Do ##class(isc.bytehunter.collect.Databases).Directories(.dirs)
        Set ns = ""
        For {
            Set ns = $order(all(ns))
            Quit:ns=""
            Do ##class(isc.bytehunter.DSTime).Locations(ns, .dirs, .seen)
        }
        Set context("seen") = ""
        Merge context("seen") = seen
    }
    Set (namespaces, ns) = ""
    For {
        Set ns = $order(context("seen", ns))
        Quit:ns=""
        Continue:'$data(context("seen", ns, dirKey))
        Set namespaces = namespaces _ $listbuild(ns)
        If '$data(context("cubesRead", ns)) {
            Kill cubes
            Set context("cubesRead", ns) = ##class(isc.bytehunter.DSTime).Cubes(ns, .cubes)
            Merge context("cubes") = cubes
        }
        If context("cubesRead", ns) '= "" {
            Set reason = "the cubes of namespace "_ns_" could not be read: "_context("cubesRead", ns)
            Return 0
        }
        If $data(context("cubes", class, ns)) {
            Set reason = "cube "_$order(context("cubes", class, ns, ""))_" in namespace "_ns_" is based on it now"
            Return 0
        }
    }
    If (finding.Kind = "dstime-deleted-class") && ##class(isc.bytehunter.DSTime).ClassExists(class, namespaces) {
        Set reason = "class "_class_" exists again"
        Quit 0
    }
    Quit 1
}

/// Copy the node into the staging global and export that, in GOF format (7), without display
ClassMethod Export(finding As isc.bytehunter.data.OrphanFinding, key As %String, file As %String, ByRef context) As %Status
{
    Set class = $qsubscript(key, 1), sc = ..Stage()
    Quit:$$$ISERR(sc) sc
    Try {
        Merge @..Staging()@(class) = @..Reference(..Directory(finding, .context))@(class)
        Set sc = ..WriteStaging(file)
    } Catch ex {
        Do ..Unstage()
        Set sc = ex.AsStatus()
    }
    Quit sc
}

ClassMethod Delete(finding As isc.bytehunter.data.OrphanFinding, key As %String, ByRef context) As %Status
{
    Kill @..Reference(..Directory(finding, .context))@($qsubscript(key, 1))
    Quit $$$OK
}

/// Import the staging global and put back the entries that are not there now: entries added or changed since
/// stay as they are
ClassMethod Restore(deletion As isc.bytehunter.data.Deletion, key As %String, file As %String) As %Status
{
    Do ##class(isc.bytehunter.collect.Databases).Directories(.dirs)
    Quit:'$data(dirs(deletion.Database), dir) $$$ERROR($$$GeneralError, "Database "_deletion.Database_" not found")
    Set class = $qsubscript(key, 1)
    Set sc = ..Unpack(file, .staged)
    Try {
        Do:$$$ISOK(sc) ..MergeMissing($name(@staged@(class)), $name(@..Reference(dir)@(class)))
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Do ..Unstage()
    Quit sc
}

/// The directory of the finding's database
ClassMethod Directory(finding As isc.bytehunter.data.OrphanFinding, ByRef context) As %String [ Private ]
{
    If '$data(context("dirs")) {
        Do ##class(isc.bytehunter.collect.Databases).Directories(.dirs)
        Set context("dirs") = ""
        Merge context("dirs") = dirs
    }
    Quit $get(context("dirs", finding.Database))
}

/// Extended reference to ^OBJ.DSTIME in a database directory
ClassMethod Reference(dir As %String) As %String [ Private ]
{
    Quit "^|""^^" _ dir _ """|OBJ.DSTIME"
}

}
