/// Analyzer B: globals a class used to store its data in, left behind when the class was deleted
/// (deleting a class keeps its data unless its extent is deleted too) or when its storage changed.
/// <ul>
/// <li><b>deleted-class:</b> the class no longer exists in any namespace that sees the global. High
/// confidence when the extent registry (%ExtentMgr.GlobalRegistry) names it, medium when only the
/// global's name looks like class storage: ^Pkg.ClsD, I, S or C, or an extent set such as ^CIH1.BYPB.1.</li>
/// <li><b>old-storage:</b> the class still exists, but its storage uses other globals now. Low confidence.
/// Without the registry only ^Pkg.ClsD, I and S: code keeps counters in ^Pkg.ClsC.</li>
/// </ul>
/// Without the registry, the name alone is not enough: product globals (^Ens.*, ^HS.*) are left out,
/// since many have such names without being class storage (^HS.IHE.v2MessageID), and one global of the
/// class must hold data shaped like class storage (see LooksLikeStorage).
/// Candidates come from the scan's snapshot: globals in non-system databases that no class stores in, in
/// any namespace that sees them. Each is checked live in those namespaces. Age: the global was already
/// there, without a class and with the same size, in a snapshot taken before the cutoff.
Class isc.bytehunter.orphans.DeletedClasses Extends isc.bytehunter.orphans.Analyzer
{

Parameter NAME = "deleted-classes";

/// Old storage (low confidence) is never deleted
Parameter DELETABLE = "deleted-class";

/// Categories of globals that are not class storage, whatever their name
Parameter SKIPCATEGORIES = ",Code,Byte Hunter,Temporary,System,Logs,Analytics,";

/// Categories of product globals: only the registry counts as evidence there
Parameter PRODUCTCATEGORIES = ",Interoperability,HealthShare,";

/// Unproven globals listed in a finding's notes
Parameter MAXREASONS = 20;

Method Run() As %Status
{
    Set sc = $$$OK
    Try {
        Kill ^||bh.o
        Set snapshot = ..Scanner.Scan.Snapshot
        If snapshot = "" {
            Do ..Progress(1, "Deleted classes: no snapshot to take the globals from")
            Quit
        }
        Do ..Progress(0, "Reading globals without a class from snapshot "_snapshot)
        Do ..Candidates(snapshot)
        Do ##class(isc.bytehunter.collect.Databases).Directories(.dirs)

        // the classes the candidates name, checked live in every namespace that sees them
        Set ns = "", total = 0
        For {
            Set ns = $order(^||bh.o("byns", ns))
            Quit:ns=""
            Set total = total + 1
        }
        // a namespace deleted since the snapshot, or one we cannot enter: its classes are unknown,
        // so the globals it sees are not judged
        $$$ThrowOnError(##class(isc.bytehunter.collect.Namespaces).List(.live))
        Set ns = "", done = 0
        For {
            Set ns = $order(^||bh.o("byns", ns))
            Quit:ns=""
            Do ..Progress(0.1 + (done / total * 0.6), "Looking up the classes of globals without a class in "_ns)
            Set done = done + 1
            If '$data(live(ns)) {
                Set ^||bh.o("unknown", ns) = ""
                Continue
            }
            Try {
                Do ..Inspect(ns)
            } Catch {
                Set ^||bh.o("unknown", ns) = ""
            }
        }

        Do ..Progress(0.7, "Comparing with an older snapshot")
        Set old = ..OldSnapshot(.oldTime)
        Do:old'="" ..ReadOld(old)
        Do ..Judge(.dirs, old)
        Do ..Report(old, $get(oldTime))
        Do ..Progress(1, "Deleted classes done")
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Kill ^||bh.o
    Quit sc
}

/// ^||bh.o("glob", db, global, ns) = category, for the globals in non-system databases that no
/// namespace attributes to a class, and ^||bh.o("byns", ns, db, global) = class from the name
Method Candidates(snapshot As %String) [ Private ]
{
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT Namespace, Database, GlobalName, ClassName, Category, SubscriptMapped"
        _ " FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = ? AND IsSystem = 0", snapshot)
    While ..Fetch(rs) {
        Set db = rs.Database, global = rs.GlobalName
        Continue:$data(skip(db, global))
        If (rs.ClassName '= "") || rs.SubscriptMapped || (..#SKIPCATEGORIES [ (","_rs.Category_","))
          || ##class(isc.bytehunter.collect.Classes).IsSharedStream(global) {
            Set skip(db, global) = ""
            Kill ^||bh.o("glob", db, global)
            Continue
        }
        Set ^||bh.o("glob", db, global, rs.Namespace) = rs.Category
    }
    Set db = ""
    For {
        Set db = $order(^||bh.o("glob", db))
        Quit:db=""
        Set global = ""
        For {
            Set global = $order(^||bh.o("glob", db, global))
            Quit:global=""
            Set class = ..ClassFromName(global), ns = ""
            For {
                Set ns = $order(^||bh.o("glob", db, global, ns))
                Quit:ns=""
                Set ^||bh.o("byns", ns, db, global) = class
            }
        }
    }
}

/// The class default storage names <var>global</var> after: ^Pkg.ClsD (data and IDs), I (indices),
/// S (streams) and C (counters). "" for other names.
ClassMethod ClassFromName(global As %String) As %String
{
    Quit:"DISC"'[$extract(global, *) ""
    Set class = $extract(global, 1, *-1)
    Quit:(class'[".")||(class'?1A.(1AN,1"."))||($extract(class, *)=".") ""
    Quit class
}

/// The extent set <var>global</var> belongs to, such as ^CIH1.BYPB for ^CIH1.BYPB.1 (USEEXTENTSET
/// storage: hashed package and class names, then a number for the data and each index, I or S),
/// "" for other names
ClassMethod ExtentSet(global As %String) As %String
{
    Quit:global'?1.6(1U,1N)1"."1.6(1U,1N)1"."1(1.N,1"I",1"S") ""
    Quit $piece(global, ".", 1, 2)
}

/// In <var>namespace</var>, for its candidates in ^||bh.o("byns", namespace): ^||bh.o("reg", db, global, class)
/// for the classes the extent registry lists as users of the global, and ^||bh.o("loc", db, global, class,
/// location) for each of those classes and the class from the name that exists, with the locations its
/// storage uses (^||bh.o("loc", db, global, class) alone when it has no storage).
/// Runs in the analysed namespace: only this class's own methods and % classes.
ClassMethod Inspect(namespace As %String) [ Private ]
{
    New $Namespace
    Set $Namespace = namespace
    Set registry = ""
    If ##class(%Dictionary.CompiledClass).%ExistsId("%ExtentMgr.GlobalRegistry") {
        Set registry = ##class(%SQL.Statement).%New()
        If $$$ISERR(registry.%Prepare("SELECT UsedBy FROM %ExtentMgr.GlobalRegistry WHERE GlobalName = ?", 0)) {
            Set registry = ""
        }
    }
    Set db = ""
    For {
        Set db = $order(^||bh.o("byns", namespace, db))
        Quit:db=""
        Set global = ""
        For {
            Set global = $order(^||bh.o("byns", namespace, db, global), 1, derived)
            Quit:global=""
            Kill classes
            Set:derived'="" classes(derived) = ""
            If $isobject(registry) {
                Set rs = registry.%Execute("^"_global)
                While ..Fetch(rs) {
                    // UsedBy is the extent: Pkg.Cls.cls
                    Set extent = rs.UsedBy, class = $select($zconvert($extract(extent, *-3, *), "L")=".cls": $extract(extent, 1, *-4), 1: extent)
                    Continue:class=""
                    Set classes(class) = "", ^||bh.o("reg", db, global, class) = ""
                }
            }
            Set class = ""
            For {
                Set class = $order(classes(class))
                Quit:class=""
                If '##class(%Dictionary.CompiledClass).%ExistsId(class) && '##class(%Dictionary.ClassDefinition).%ExistsId(class) {
                    Continue
                }
                Set ^||bh.o("loc", db, global, class) = ""
                Do ..Locations(db, global, class)
            }
        }
    }
}

/// ^||bh.o("loc", db, global, class, location) for every location the compiled storage of
/// <var>class</var> uses. Runs in the analysed namespace.
ClassMethod Locations(db As %String, global As %String, class As %String) [ Private ]
{
    Set extent = ##class(%Dictionary.CompiledProperty).%ExistsId("%Dictionary.CompiledStorage||ExtentLocation")
    Set columns = $listbuild("DataLocation", "IdLocation", "IndexLocation", "StreamLocation", "CounterLocation") _ $select(extent: $listbuild("ExtentLocation"), 1: "")
    Set rs = ..Exec("SELECT * FROM %Dictionary.CompiledStorage WHERE parent = ?", class)
    While ..Fetch(rs) {
        Set ptr = 0
        While $listnext(columns, ptr, column) {
            Set location = rs.%Get(column)
            Set:location'="" ^||bh.o("loc", db, global, class, location) = ""
        }
    }
    For sql = "SELECT Location FROM %Dictionary.CompiledStorageIndex WHERE parent %STARTSWITH ? AND Location IS NOT NULL",
              "SELECT _Global As Location FROM %Dictionary.CompiledStorageSQLMap WHERE parent %STARTSWITH ? AND _Global IS NOT NULL" {
        Set rs = ..Exec(sql, class_"||")
        While ..Fetch(rs) {
            Set ^||bh.o("loc", db, global, class, rs.Location) = ""
        }
    }
}

/// Dynamic SQL without privilege checks, usable in a namespace without byte-hunter
ClassMethod Exec(sql As %String, args...) As %SQL.StatementResult [ Private ]
{
    Set statement = ##class(%SQL.Statement).%New()
    $$$ThrowOnError(statement.%Prepare(sql, 0))
    Set rs = statement.%Execute(args...)
    If rs.%SQLCODE < 0 {
        $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message))
    }
    Quit rs
}

/// The latest completed snapshot taken at or before the cutoff, "" when there is none
Method OldSnapshot(Output time As %TimeStamp) As %String [ Private ]
{
    Set cutoff = ..CutoffLocal(), (id, time) = ""
    &sql(SELECT TOP 1 ID, StartTime INTO :id, :time FROM isc_bytehunter_data.Snapshot
         WHERE Status = 'completed' AND StartTime <= :cutoff ORDER BY StartTime DESC, ID DESC)
    Quit $select(SQLCODE=0: id, 1: "")
}

/// ^||bh.o("old", db, global) = allocated MB in snapshot <var>old</var>, and ^||bh.o("owned", db, global)
/// when a class stored in it then
Method ReadOld(old As %String) [ Private ]
{
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT Database, Name, AllocatedMB FROM isc_bytehunter_data.GlobalStat WHERE Snapshot = ?", old)
    While ..Fetch(rs) {
        If $data(^||bh.o("glob", rs.Database, rs.Name)) {
            Set ^||bh.o("old", rs.Database, rs.Name) = +rs.AllocatedMB
        }
    }
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT Database, GlobalName FROM isc_bytehunter_data.NamespaceGlobal WHERE Snapshot = ? AND ClassName IS NOT NULL", old)
    While ..Fetch(rs) {
        If $data(^||bh.o("glob", rs.Database, rs.GlobalName)) {
            Set ^||bh.o("owned", rs.Database, rs.GlobalName) = ""
        }
    }
}

/// Decide each candidate. ^||bh.o("group", db, kind, target) = $lb(confidence, class, evidence, product)
/// and ^||bh.o("member", db, kind, target, global) = $lb(namespace, bytes, reason), reason "" when proven old enough.
/// ^||bh.o("changed", db, kind, target) = a global of the group that changed since the old snapshot.
/// ^||bh.o("shaped", db, kind, target): a global of the group holds data shaped like class storage.
Method Judge(ByRef dirs, old As %String) [ Private ]
{
    Set judge = ..Namespaces(), db = ""
    For {
        Set db = $order(^||bh.o("glob", db))
        Quit:db=""
        Set dir = $get(dirs(db))
        Continue:dir=""
        Set global = ""
        For {
            Set global = $order(^||bh.o("glob", db, global))
            Quit:global=""
            Set ns = ..FirstJudged(db, global, judge, .unknown)
            If (ns="") || unknown {
                Continue
            }
            // the classes it belongs to: still storing in it, existing elsewhere, or gone
            Set stored = 0, existing = "", class = ""
            For {
                Set class = $order(^||bh.o("loc", db, global, class))
                Quit:class=""
                Set:existing="" existing = class
                Set location = ""
                For {
                    Set location = $order(^||bh.o("loc", db, global, class, location))
                    If (location="") || stored {
                        Quit
                    }
                    If ##class(isc.bytehunter.collect.Classes).GlobalName(location)=global {
                        Set stored = 1
                    }
                }
            }
            Continue:stored
            Set registeredClass = $order(^||bh.o("reg", db, global, ""))
            Set derived = ..ClassFromName(global), extentSet = ..ExtentSet(global)
            If (registeredClass="") && (derived="") && (extentSet="") {
                Continue
            }
            Set product = ..#PRODUCTCATEGORIES [ (","_$get(^||bh.o("glob", db, global, ns))_",")
            If product && (registeredClass="") {
                Continue
            }
            // a class's own code may keep data next to its storage, such as counters in ^Pkg.ClsC
            If (existing'="") && (registeredClass="") && ($extract(global, *)="C") {
                Continue
            }
            If existing '= "" {
                Set kind = "old-storage", target = existing, confidence = "low", evidence = $select(registeredClass'="": "registry", 1: "name")
            } ElseIf registeredClass '= "" {
                Set kind = "deleted-class", target = registeredClass, confidence = "high", evidence = "registry"
            } ElseIf derived '= "" {
                Set kind = "deleted-class", target = derived, confidence = "medium", evidence = "name"
            } Else {
                Set kind = "deleted-class", target = "^"_extentSet_".*", confidence = "medium", evidence = "extentset"
            }
            // still there, and its size now
            Set ref = "^|""^^" _ dir _ """|" _ global
            Continue:'$data(@ref)
            Set mb = ..AllocatedMB(dir, global)
            If (registeredClass="") && ..LooksLikeStorage(ref, global) {
                Set ^||bh.o("shaped", db, kind, target) = ""
            }
            Set ^||bh.o("group", db, kind, target) = $listbuild(confidence, target, evidence, product)
            Set reason = ..Reason(db, global, old, mb)
            Set ^||bh.o("member", db, kind, target, global) = $listbuild(ns, mb * 1048576 \ 1, reason)
            Set:$extract(reason, 1, 7)="changed" ^||bh.o("changed", db, kind, target) = global
        }
    }
}

/// The data of <var>global</var> (at <var>ref</var>) is shaped like class storage, for the part of the
/// storage its name stands for: the last letter of default storage names, the last part of extent sets.
/// Data (D, .1): its first row is a list. Index (I, or .2 and up): its first subscript is an index name
/// with nodes below it. Stream (S): its first subscript is a stream ID with chunks below it.
/// Counters (C) are never evidence by themselves.
ClassMethod LooksLikeStorage(ref As %String, global As %String) As %Boolean [ Private ]
{
    Set first = $order(@ref@(""))
    Quit:first="" 0
    Set part = $select(..ExtentSet(global)'="": $piece(global, ".", *), 1: $extract(global, *))
    If (part = "D") || (part = "1") {
        Set row = $get(@ref@(first))
        Quit (row '= "") && $listvalid(row)
    }
    // bitmap extents: ^Pkg.ClsI("$Cls", chunk)
    If (part="I") || (part?1.N) {
        Quit (first?1(1A,1"$").AN) && ($data(@ref@(first)) >= 10)
    }
    Quit:part="S" (first?1.N) && ($data(@ref@(first)) >= 10)
    Quit 0
}

/// The first judged namespace that sees <var>global</var>, "" when none does. <var>unknown</var>:
/// a namespace that sees it could not be inspected.
Method FirstJudged(db As %String, global As %String, judge As %String, Output unknown As %Boolean) As %String [ Private ]
{
    Set (ns, first) = "", unknown = 0
    For {
        Set ns = $order(^||bh.o("glob", db, global, ns))
        Quit:ns=""
        Set:$data(^||bh.o("unknown", ns)) unknown = 1
        If (first="") && ((judge="") || ((","_judge_",")[(","_ns_","))) {
            Set first = ns
        }
    }
    Quit first
}

/// Allocated MB of a global, counted now (fast: from the pointer blocks)
ClassMethod AllocatedMB(dir As %String, global As %String) As %Numeric [ Private ]
{
    Set sc = ##class(%GlobalEdit).GetGlobalSize(dir, global, .allocated, , 1)
    Quit $select($$$ISOK(sc): +$get(allocated), 1: 0)
}

/// Why the age of <var>global</var> is not proven, "" when it is
Method Reason(db As %String, global As %String, old As %String, mb As %Numeric) As %String [ Private ]
{
    Quit:old="" "no snapshot from before the cutoff"
    Quit:'$data(^||bh.o("old", db, global), oldMB) "not in snapshot "_old_" yet"
    Quit:$data(^||bh.o("owned", db, global)) "a class still stored in it in snapshot "_old
    Quit:$fnumber(oldMB, "", 3)'=$fnumber(mb, "", 3) "changed since snapshot "_old_" ("_$fnumber(oldMB, ",", 3)_" MB then, "_$fnumber(mb, ",", 3)_" MB now)"
    Quit ""
}

/// One finding per class (or extent set) and database
Method Report(old As %String, oldTime As %TimeStamp) [ Private ]
{
    Set none = "None: no snapshot from before "_..CutoffLocal()_". Snapshots are kept "
        _ ##class(isc.bytehunter.Config).Get("RetentionDays")_" days (RetentionDays), so a longer minimum age cannot be proven"
    Set snapshot = "snapshot "_old_" of "_oldTime_", the latest taken before "_..CutoffLocal()
    Set (db, n) = ""
    For {
        Set db = $order(^||bh.o("group", db))
        Quit:db=""
        Set kind = ""
        For {
            Set kind = $order(^||bh.o("group", db, kind))
            Quit:kind=""
            Set target = ""
            For {
                Set target = $order(^||bh.o("group", db, kind, target), 1, info)
                Quit:target=""
                // a name that looks like class storage must come with data that does
                If ($list(info, 3)'="registry") && '$data(^||bh.o("shaped", db, kind, target)) {
                    Continue
                }
                Set n = n + 1, (count, unproven, bytes, reasons) = 0, (ns, names, why) = ""
                // something still writes to one of its globals: none of them is proven unused
                Set changed = $get(^||bh.o("changed", db, kind, target)), global = ""
                For {
                    Set global = $order(^||bh.o("member", db, kind, target, global), 1, member)
                    Quit:global=""
                    Set:ns="" ns = $list(member, 1)
                    Set names = names _ $select(names="": "", 1: ", ") _ "^" _ global
                    If ($list(member, 3)="") && (changed'="") {
                        Set $list(member, 3) = "^"_changed_" changed since snapshot "_old
                    }
                    If $list(member, 3) = "" {
                        Set ^||bh.o("cand", n, "^"_global) = $list(member, 2)
                        Set count = count + 1, bytes = bytes + $list(member, 2)
                    } Else {
                        Set unproven = unproven + 1, reasons = reasons + 1
                        Set:reasons<=..#MAXREASONS why = why _ $select(why="": "", 1: "; ") _ "^" _ global _ ": " _ $list(member, 3)
                    }
                }
                Set:reasons>..#MAXREASONS why = why _ "; and " _ (reasons - ..#MAXREASONS) _ " more"
                Set notes = ..Notes(kind, info, names, count + unproven > 1) _ " Size: the space allocated to the "_$select(count + unproven > 1: "globals.", 1: "global.")
                    _ $select(why="": "", 1: " Not counted, age not proven: "_why_".")
                Set proof = $select(old="": none, count: "Present without a class, and the same size, in "_snapshot, 1: "Not proven, compared with "_snapshot_": see the notes")
                Do ..AddFinding(kind, ns, db, target, count, unproven, bytes, 1, $list(info, 1), proof, notes, n)
            }
        }
    }
}

/// <var>plural</var>: <var>names</var> lists more than one global
Method Notes(kind As %String, info As %List, names As %String, plural As %Boolean) As %String [ Private ]
{
    Set class = $list(info, 2), evidence = $list(info, 3)
    Set them = $select(plural: "them", 1: "it"), they = $select(plural: "they", 1: "it")
    If kind = "old-storage" {
        Set text = class _ " exists, but its storage no longer uses " _ names _ ": left behind by a storage change, or used by code outside the class."
    } ElseIf evidence = "registry" {
        Set text = "The extent registry (%ExtentMgr.GlobalRegistry) lists " _ names _ " as storage of " _ class
            _ ", which no longer exists in any namespace that sees " _ them _ ". Deleting a class keeps its data unless its extent is deleted too."
    } ElseIf evidence = "name" {
        Set text = "No class stores in " _ names _ ", and " _ $select(plural: "their names follow", 1: "its name follows") _ " the default storage of " _ class
            _ " (^" _ class _ "D, I, S and C), which does not exist in any namespace that sees " _ them _ ". The extent registry does not"
            _ " know " _ them _ ", but " _ they _ " hold data shaped like class storage: " _ they _ " may be older than the registry, or copied from another system."
    } Else {
        Set text = "No class stores in " _ names _ ", and " _ $select(plural: "their names look", 1: "its name looks") _ " like an extent set (USEEXTENTSET storage, hashed package and"
            _ " class names), so the class cannot be told from the name. The extent registry does not know " _ them _ ", but " _ they
            _ " hold data shaped like class storage."
    }
    Quit text
}


/// Before deleting a global (key ^Global): it is still there, it and the other globals of the class have
/// the size the scan measured, no class in a namespace that sees it stores in it now, and the deleted
/// class has not come back
ClassMethod Verify(finding As isc.bytehunter.data.OrphanFinding, key As %String, bytes As %String, ByRef context, Output reason As %String) As %Boolean
{
    Set reason = "", global = $extract(key, 2, *)
    Set dir = ..Directory(finding, .context)
    If dir = "" {
        Set reason = "database "_finding.Database_" not found"
        Quit 0
    }
    If '$data(@..Reference(dir, global)) {
        Set reason = "the global is gone already"
        Quit 0
    }
    // like the scan: when one global of the class changed, something still writes to it, and none goes
    If '$data(context("changed")) {
        Set context("changed") = "", candidates = ##class(isc.bytehunter.data.OrphanScan).#CANDIDATES, other = ""
        For {
            Set other = $order(@candidates@(finding.Scan.%Id(), finding.%Id(), other), 1, was)
            Quit:other=""
            Set now = ..AllocatedMB(dir, $extract(other, 2, *)) * 1048576 \ 1
            If '$data(@..Reference(dir, $extract(other, 2, *))) || (now=was) {
                Continue
            }
            Set context("changed") = other _ " changed since the scan: " _ $fnumber(was / 1048576, ",", 3) _ " MB then, " _ $fnumber(now / 1048576, ",", 3) _ " MB now"
            Quit
        }
    }
    If context("changed") '= "" {
        Set reason = context("changed")
        Quit 0
    }
    // the namespaces that see the global in this database, and the classes storing in globals there now
    Set dirKey = ##class(isc.bytehunter.collect.Namespaces).DirectoryKey(dir)
    If '$data(context("namespaces")) {
        $$$ThrowOnError(##class(isc.bytehunter.collect.Namespaces).List(.all))
        Merge context("namespaces") = all
    }
    Set target = finding.Target, ns = ""
    For {
        Set ns = $order(context("namespaces", ns))
        Quit:ns=""
        If ##class(isc.bytehunter.collect.Namespaces).DirectoryKey(##class(isc.bytehunter.collect.Namespaces).Resolve(ns, global))'=dirKey {
            Continue
        }
        If '$data(context("owners", ns)) && '$data(context("failed", ns)) {
            Kill owners
            Set sc = ##class(isc.bytehunter.collect.Classes).Collect(ns, .owners)
            Set:$$$ISERR(sc) context("failed", ns) = $system.Status.GetOneErrorText(sc)
            Set context("owners", ns) = ""
            Merge context("owners", ns) = owners
        }
        If $data(context("failed", ns), error) {
            Set reason = "the classes of namespace "_ns_" could not be read: "_error
            Return 0
        }
        If $data(context("owners", ns, global), owner) {
            Set reason = "class "_$list(owner, 1)_" stores in it now, in namespace "_ns
            Return 0
        }
        // the class the registry or the name pointed to (an extent set has no known class)
        If ($extract(target) '= "^") && ($data(^|ns|oddCOM(target)) || $data(^|ns|oddDEF(target))) {
            Set reason = "class "_target_" exists again, in namespace "_ns
            Return 0
        }
    }
    Quit 1
}

/// The whole global, exported in GOF format (7) through the database's implied namespace, without display
ClassMethod Export(finding As isc.bytehunter.data.OrphanFinding, key As %String, file As %String, ByRef context) As %Status
{
    Set dir = ..Directory(finding, .context)
    Set sc = ##class(%Library.Global).Export("^^"_dir, $extract(key, 2, *), file, 7, , "-d")
    Quit:$$$ISERR(sc) sc
    Quit:##class(%File).GetFileSize(file)<=0 $$$ERROR($$$GeneralError, "The export of "_key_" to "_file_" is empty")
    Quit $$$OK
}

ClassMethod Delete(finding As isc.bytehunter.data.OrphanFinding, key As %String, ByRef context) As %Status
{
    Kill @..Reference(..Directory(finding, .context), $extract(key, 2, *))
    Quit $$$OK
}

/// Import the global back from its export. When the global exists again (a class created again with that
/// storage), importing would overwrite its nodes and its ID counter with the old values: then the export
/// goes to IRISTEMP first, and only the same data counts as restored (put back by an earlier restore).
ClassMethod Restore(deletion As isc.bytehunter.data.Deletion, key As %String, file As %String) As %Status
{
    Do ##class(isc.bytehunter.collect.Databases).Directories(.dirs)
    Quit:'$data(dirs(deletion.Database), dir) $$$ERROR($$$GeneralError, "Database "_deletion.Database_" not found")
    Set live = ..Reference(dir, $extract(key, 2, *))
    Quit:'$data(@live) ##class(%Library.Global).Import("^^"_dir, "*", file, 7)
    Quit ..SameAsExport(live, key, file)
}

/// The globals of a class come back together or not at all: when one of them exists again with other data (a
/// class created again), its index global must not come back either, with entries for the old objects
ClassMethod Preflight(deletion As isc.bytehunter.data.Deletion, ByRef files) As %String
{
    Do ##class(isc.bytehunter.collect.Databases).Directories(.dirs)
    Quit:'$data(dirs(deletion.Database), dir) "database "_deletion.Database_" not found"
    Set (file, refusal) = ""
    For {
        Set file = $order(files(file))
        Quit:file=""
        Set key = ""
        For {
            Set key = $order(files(file, key))
            Quit:key=""
            Set live = ..Reference(dir, $extract(key, 2, *))
            Continue:'$data(@live)
            Set sc = ..SameAsExport(live, key, file)
            If $$$ISERR(sc) {
                Set refusal = refusal _ $select(refusal="": "", 1: "; ") _ $system.Status.GetErrorText(sc)
            }
        }
    }
    Quit refusal
}

/// The live global <var>live</var> holds what the export <var>file</var> of <var>key</var> holds: imported
/// into IRISTEMP, under the staging lock, compared, and removed again
ClassMethod SameAsExport(live As %String, key As %String, file As %String) As %Status [ Private ]
{
    Set sc = ..Stage()
    Quit:$$$ISERR(sc) sc
    Set temp = ..Reference(..TempDirectory(), $extract(key, 2, *)), own = '$data(@temp)
    Try {
        If 'own {
            Set sc = $$$ERROR($$$GeneralError, key_" exists again, and IRISTEMP has a global of that name too: not restored")
        } Else {
            Set sc = ##class(%Library.Global).Import("^^"_..TempDirectory(), "*", file, 7)
            If $$$ISOK(sc) && '..Same(live, temp) {
                Set sc = $$$ERROR($$$GeneralError, key_" exists again, with other data (was the class created again?): not restored")
            }
        }
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Kill:own @temp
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

/// Extended reference to a global in a database directory
ClassMethod Reference(dir As %String, global As %String) As %String [ Private ]
{
    Quit "^|""^^" _ dir _ """|" _ global
}

/// The next row of <var>rs</var>, 0 at its end; throws when fetching failed, so that a part is never taken
/// for the whole (a reference not read could get its stream or object deleted)
ClassMethod Fetch(rs As %SQL.StatementResult) As %Boolean [ Private ]
{
    Quit:rs.%Next() 1
    If rs.%SQLCODE < 0 {
        $$$ThrowStatus($$$ERROR($$$SQLError, rs.%SQLCODE, rs.%Message))
    }
    Quit 0
}

}
