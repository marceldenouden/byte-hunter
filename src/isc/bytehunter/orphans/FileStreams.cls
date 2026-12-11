/// Analyzer D: file streams that nothing refers to any more, and references to files that are gone.
/// <ul>
/// <li><b>unreferenced-file:</b> stream files (*.stream) that no object in any namespace refers to. High
/// confidence for a folder only one class writes to (LOCATION parameter), medium for the stream folder of a
/// database, where the file streams of all classes of its namespaces go, and standalone ones too.</li>
/// <li><b>orphan-body-file:</b> files only message bodies the interop analyzer found orphaned in this scan
/// refer to. They are not part of the bodies' own size.</li>
/// <li><b>missing-file:</b> objects that refer to a stream file that does not exist: broken streams.</li>
/// </ul>
/// Folders: the stream folder of every non-system database that is the default database of a namespace
/// (Config.Databases StreamLocation, by default the database folder's stream folder), and the folders of
/// LOCATION parameters and references. The references come from isc.bytehunter.orphans.References, by file
/// name: a name any reference has counts as referenced, whatever folder it is in. A folder a namespace
/// writes to whose references could not all be read is not judged. With a namespace filter the references
/// of the judged namespaces are read first; all the others only when a folder of a judged namespace holds
/// stream files, since a file can be referenced by its path from any namespace.
/// Age: the file was last changed before the cutoff. Size: the file's size on disk, outside the database.
Class isc.bytehunter.orphans.FileStreams Extends isc.bytehunter.orphans.Analyzer
{

Parameter NAME = "file-streams";

/// Files held by orphaned bodies, and references to missing files, are not deleted (see Refuse)
Parameter DELETABLE = "unreferenced-file";

/// Files per export folder when deleting, and at most about this many bytes
Parameter EXPORTBATCH = 1000;

Parameter EXPORTBYTES = 104857600;

/// An export is a folder with copies of the files
Parameter EXPORTEXTENSION;

/// Unjudged folders listed in the scan's message
Parameter MAXUNJUDGED = 10;

Method Run() As %Status
{
    Set sc = $$$OK
    Try {
        Kill ^||bh.o
        Set references = ..Scanner.References
        Set judge = ..Namespaces()
        Do references.Mark($this, 0, $select(judge="": 0.8, 1: 0.4), "judged")
        Do ..Folders(.folders, .defaults)
        // a file can be referenced by its path from any namespace: with a namespace filter, read the
        // others too, but only when a folder of a judged namespace holds stream files at all
        If (judge '= "") && ..AnyFiles(.folders, judge) && 'references.ReadAll() {
            Do references.Mark($this, 0.4, 0.8, "all")
            Do ..Folders(.folders, .defaults)
        }
        Set (skipped, failedAny) = "", (unjudged, done, count) = 0
        Set ns = ""
        For {
            Set ns = $order(references.Failed(ns))
            Quit:ns=""
            Set failedAny = ns
        }
        Set key = ""
        For {
            Set key = $order(folders(key))
            Quit:key=""
            Set count = count + 1
        }
        For {
            Set key = $order(folders(key), 1, info)
            Quit:key=""
            Set done = done + 1
            Set folder = $list(info, 1), db = $list(info, 2)
            If (db'="") && ##class(isc.bytehunter.collect.Databases).IsSystem(db) {
                Continue
            }
            Set ns = ..FirstJudged(.folders, key, judge)
            Continue:ns=""
            Set why = ..Unjudged(.folders, key, references, failedAny, db)
            If why '= "" {
                Set unjudged = unjudged + 1
                Set:unjudged<=..#MAXUNJUDGED skipped = skipped _ $select(skipped="": "", 1: "; ") _ folder _ " (" _ why _ ")"
                Continue
            }
            Continue:'##class(%File).DirectoryExists(folder)
            Do ..Progress(0.8 + (done / count * 0.15), "Checking the files in "_folder)
            Do ..Sweep(.folders, key, ns, folder, db)
        }
        Do ..Progress(0.95, "Looking for references to files that are gone")
        Do ..Missing(.defaults, judge)
        Set:unjudged>..#MAXUNJUDGED skipped = skipped _ "; and " _ (unjudged - ..#MAXUNJUDGED) _ " more"
        Do:skipped'="" ..Note("Stream folders not judged: "_skipped)
        Do ..Progress(1, "File streams done")
    } Catch ex {
        Set sc = ex.AsStatus()
    }
    Kill ^||bh.o
    Quit sc
}

/// folders(key) = $lb(folder, database) with folders(key, "ns", namespace) for the namespaces that write to
/// it and folders(key, "writers", class) for the classes, and defaults(namespace) = $lb(folder, database)
/// of its default database
Method Folders(Output folders, Output defaults) [ Private ]
{
    Kill folders, defaults
    Do ##class(isc.bytehunter.collect.Databases).StreamFolders(.dbFolders)
    $$$ThrowOnError(##class(isc.bytehunter.collect.Namespaces).List(.all))
    Set ns = ""
    For {
        Set ns = $order(all(ns))
        Quit:ns=""
        Set db = ##class(isc.bytehunter.collect.Namespaces).GlobalsDatabase(ns)
        If (db="") || '$data(dbFolders(db), folder) {
            Continue
        }
        Set defaults(ns) = $listbuild(folder, db)
        Do ..AddFolder(.folders, folder, db, ns)
    }
    // the folders of LOCATION parameters (* is the namespace's default) and of references
    For node = "folder", "fileref" {
        Set ns = ""
        For {
            Set ns = $order(^||bh.r(node, ns))
            Quit:ns=""
            Set folder = ""
            For {
                Set folder = $order(^||bh.r(node, ns, folder))
                Quit:folder=""
                If folder = "*" {
                    Continue:'$data(defaults(ns), default)
                    Set key = ..FolderKey($list(default, 1))
                } Else {
                    Set key = ..AddFolder(.folders, folder, "", ns)
                    Continue:key=""
                }
                Continue:node'="folder"
                Set class = ""
                For {
                    Set class = $order(^||bh.r(node, ns, folder, class))
                    Quit:class=""
                    Set folders(key, "writers", class) = ""
                }
            }
        }
    }
}

/// Add a folder, return its key; "" for a folder that is not an absolute path (an ID with a slash in it
/// that is not a file name)
ClassMethod AddFolder(ByRef folders, folder As %String, db As %String, ns As %String) As %String [ Private ]
{
    Quit:'..IsAbsolute(folder) ""
    Set folder = ##class(%File).NormalizeDirectory(folder)
    Quit:folder="" ""
    Set key = ..FolderKey(folder)
    Set:'$data(folders(key)) folders(key) = $listbuild(folder, db)
    If (db'="") && ($list(folders(key), 2)="") {
        Set $list(folders(key), 2) = db
    }
    Set folders(key, "ns", ns) = ""
    Quit key
}

/// /folder, C:\folder or \\server\share
ClassMethod IsAbsolute(folder As %String) As %Boolean [ Private ]
{
    Quit:$zversion(1)=2 (folder?1A1":"1(1"\",1"/").E)||($extract(folder, 1, 2)="\\")
    Quit $extract(folder)="/"
}

/// True when a folder a judged namespace writes to holds stream files
ClassMethod AnyFiles(ByRef folders, judge As %String) As %Boolean [ Private ]
{
    Set key = ""
    For {
        Set key = $order(folders(key), 1, info)
        Quit:key=""
        Continue:..FirstJudged(.folders, key, judge)=""
        Set folder = $list(info, 1)
        Continue:'##class(%File).DirectoryExists(folder)
        Set rs = ##class(%ResultSet).%New("%File:FileSet")
        $$$ThrowOnError(rs.Execute(folder, "*.stream", , 0))
        While rs.Next() {
            Return:rs.Get("Type")="F" 1
        }
    }
    Quit 0
}

ClassMethod FolderKey(folder As %String) As %String [ Private ]
{
    Quit ##class(isc.bytehunter.collect.Namespaces).DirectoryKey(##class(%File).NormalizeDirectory(folder))
}

/// The first judged namespace that writes to the folder <var>key</var>, "" when none does
ClassMethod FirstJudged(ByRef folders, key As %String, judge As %String) As %String [ Private ]
{
    Set ns = ""
    For {
        Set ns = $order(folders(key, "ns", ns))
        Quit:ns=""
        Return:(judge="")||((","_judge_",")[(","_ns_",")) ns
    }
    Quit ""
}

/// Why the folder <var>key</var> cannot be judged, "" when it can. A namespace that could not be read at
/// all may have written to any folder other than a database's.
Method Unjudged(ByRef folders, key As %String, references As isc.bytehunter.orphans.References, failedAny As %String, db As %String) As %String [ Private ]
{
    Set ns = ""
    For {
        Set ns = $order(folders(key, "ns", ns))
        Quit:ns=""
        Return:$data(references.Failed(ns), error) "namespace "_ns_" could not be read: "_error
        Return:$data(^||bh.r("fileunsure", ns), why) "the references of "_why
    }
    If (db="") && (failedAny'="") {
        Quit "namespace "_failedAny_" could not be read"
    }
    Quit ""
}

/// The stream files of one folder: referenced, held only by orphan bodies, old enough, or too young to tell
Method Sweep(ByRef folders, key As %String, ns As %String, folder As %String, db As %String) [ Private ]
{
    Set cutoff = ..CutoffLocal(), windows = ($zversion(1) = 2)
    Set (count, unproven, bytes, held, heldBytes) = 0, heldConfidence = "high"
    Set rs = ##class(%ResultSet).%New("%File:FileSet")
    $$$ThrowOnError(rs.Execute(folder, "*.stream", , 0))
    While rs.Next() {
        Continue:rs.Get("Type")'="F"
        Set name = rs.Get("ItemName"), size = +rs.Get("Size")
        Set:windows name = $zconvert(name, "L")
        Continue:$data(^||bh.r("file", name))
        If $data(^||bh.r("filehold", name), body) {
            Set ^||bh.o("cand", "held", name) = size, held = held + 1, heldBytes = heldBytes + size
            Set classes($list(body, 1)) = $get(classes($list(body, 1))) + 1
            Set:$list(body, 2)'="high" heldConfidence = "medium"
            Continue
        }
        // ODBC time stamps sort as strings
        If cutoff ]] $extract(rs.Get("DateModified"), 1, 19) {
            Set ^||bh.o("cand", "free", name) = size, count = count + 1, bytes = bytes + size
        } Else {
            Set unproven = unproven + 1
        }
    }

    // who writes here: one class through its LOCATION parameter, or the namespaces of a database
    Set (class, writers) = "", classes = 0
    For {
        Set class = $order(folders(key, "writers", class))
        Quit:class=""
        Set classes = classes + 1
        Set:classes<=5 writers = writers _ $select(writers="": "", 1: ", ") _ class
    }
    Set:classes>5 writers = writers _ " and " _ (classes - 5) _ " more"
    Set confidence = $select((db="")&&(classes=1): "high", 1: "medium")
    Set size = " Size: the files on disk, outside the database."
    Set notes = $select(db'="": "The stream folder of database "_db_": file streams of the classes of the namespaces that use it"
            _ $select(writers'="": " ("_writers_")", 1: "")_", and file streams saved on their own, go here.",
        writers'="": "The LOCATION folder of "_writers_".",
        1: "A folder references point to.")
        _ " No object in a namespace refers to these files." _ size
    Do ..AddFinding("unreferenced-file", ns, db, folder, count, unproven, bytes, 1, confidence,
        "A file counts when it was last changed before "_cutoff_", from its modification time", notes, "free")

    Set (class, list) = ""
    For {
        Set class = $order(classes(class), 1, files)
        Quit:class=""
        Set list = list _ $select(list="": "", 1: ", ") _ class _ " (" _ $fnumber(files, ",") _ ")"
    }
    Do ..AddFinding("orphan-body-file", ns, db, folder, held, 0, heldBytes, 1, heldConfidence,
        "Held only by message bodies this scan found orphaned, which are proven older than the minimum age",
        "Stream files that only orphaned message bodies refer to: " _ list _ ". They are not part of the bodies' own size,"
        _ " and are freed when the bodies are deleted with their streams." _ size, "held")
    Kill ^||bh.o("cand")
}

/// References to stream files that do not exist, per namespace and class
Method Missing(ByRef defaults, judge As %String) [ Private ]
{
    Set ns = ""
    For {
        Set ns = $order(^||bh.r("fileref", ns))
        Quit:ns=""
        Continue:(judge'="")&&((","_judge_",")'[(","_ns_","))
        Kill found
        Set folder = ""
        For {
            Set folder = $order(^||bh.r("fileref", ns, folder))
            Quit:folder=""
            Set path = $select(folder="*": $listget($get(defaults(ns)), 1), ..IsAbsolute(folder): ##class(%File).NormalizeDirectory(folder), 1: "")
            Continue:path=""
            Set name = ""
            For {
                Set name = $order(^||bh.r("fileref", ns, folder, name), 1, class)
                Quit:name=""
                Continue:##class(%File).Exists(path_name)
                Set found(class) = $get(found(class)) + 1, ^||bh.o("cand", "missing "_class, path_name) = 0
            }
        }
        Set class = ""
        For {
            Set class = $order(found(class), 1, files)
            Quit:class=""
            Do ..AddFinding("missing-file", ns, $listget($get(defaults(ns)), 2), class, files, 0, 0, 1, "high",
                "Not about age: the files do not exist",
                "Objects of " _ class _ " refer to stream files that do not exist: reading those streams fails or gives nothing."
                _ " Something deleted the files, or the stream folder moved.", "missing "_class)
        }
    }
}

/// Deleting (see orphans.Cleaner): files of orphaned bodies belong to bodies that still exist, and a missing
/// file is nothing to delete
ClassMethod Refuse(finding As isc.bytehunter.data.OrphanFinding) As %String
{
    Quit:finding.Kind="orphan-body-file" "These files belong to message bodies that still exist: delete the bodies (their body-without-header finding) and the files go with them"
    Quit:finding.Kind="missing-file" "Nothing to delete: objects refer to files that do not exist"
    Quit ""
}

/// Check one file again. Once per deletion, the references of every namespace are read again
/// (References:CheckFiles; references from orphaned bodies count too). Then the file must still exist, still
/// have the size the scan measured, still be last changed before the cutoff, and nothing may refer to it.
ClassMethod Verify(finding As isc.bytehunter.data.OrphanFinding, key As %String, bytes As %String, ByRef context, Output reason As %String) As %Boolean
{
    Set reason = ""
    If '$data(context("ready")) {
        Set context("folder") = ##class(%File).NormalizeDirectory(finding.Target), context("cutoff") = finding.Scan.Cutoff
        Set context("ready") = $select(##class(%File).DirectoryExists(context("folder")): ##class(isc.bytehunter.orphans.References).%New().CheckFiles(),
            1: "the folder "_finding.Target_" no longer exists")
    }
    If context("ready") '= "" {
        Set reason = context("ready")
        Quit 0
    }
    Set path = ##class(%File).NormalizeFilename(key, context("folder"))
    If '##class(%File).Exists(path) {
        Set reason = "it is gone already"
        Quit 0
    }
    Set size = ##class(%File).GetFileSize(path)
    If size '= bytes {
        Set reason = "its size changed since the scan ("_bytes_" to "_size_" bytes): it is in use"
        Quit 0
    }
    // ODBC time stamps sort as strings, as in Sweep
    Set modified = $zdatetime(##class(%File).GetFileDateModified(path), 3)
    If '(context("cutoff") ]] modified) {
        Set reason = "it was changed "_modified_", after the cutoff"
        Quit 0
    }
    If $data(^||bh.r("file", key)) || $data(^||bh.r("filehold", key)) {
        Set reason = "an object refers to it now"
        Quit 0
    }
    Quit 1
}

/// Copy the files into the export folder <var>file</var>
ClassMethod ExportBatch(finding As isc.bytehunter.data.OrphanFinding, ByRef keys, file As %String, ByRef context) As %Status
{
    Set folder = ##class(%File).NormalizeDirectory(file)
    Quit:'##class(%File).CreateDirectoryChain(folder) $$$ERROR($$$GeneralError, "Cannot create the export folder "_folder)
    Set key = ""
    For {
        Set key = $order(keys(key))
        Quit:key=""
        Set from = ##class(%File).NormalizeFilename(key, context("folder")), to = ##class(%File).NormalizeFilename(key, folder)
        If '##class(%File).CopyFile(from, to, 0, .rc) {
            Return $$$ERROR($$$GeneralError, "Cannot copy "_from_" to "_to_" (error "_$get(rc)_")")
        }
        If ##class(%File).GetFileSize(to)'=##class(%File).GetFileSize(from) {
            Return $$$ERROR($$$GeneralError, "The copy of "_from_" in "_folder_" is incomplete")
        }
    }
    Quit $$$OK
}

ClassMethod Delete(finding As isc.bytehunter.data.OrphanFinding, key As %String, ByRef context) As %Status
{
    Set path = ##class(%File).NormalizeFilename(key, context("folder"))
    Quit:'##class(%File).Delete(path, .rc) $$$ERROR($$$GeneralError, "Cannot delete "_path_" (error "_$get(rc)_")")
    Quit $$$OK
}

/// Copy the files back from the export folder <var>file</var>; a file that exists again is left alone, and
/// counts as restored when it is the same as its copy. Their modification time is the time of the restore.
ClassMethod RestoreBatch(deletion As isc.bytehunter.data.Deletion, ByRef keys, file As %String) As %Status
{
    Set folder = ##class(%File).NormalizeDirectory(deletion.Target), from = ##class(%File).NormalizeDirectory(file), sc = $$$OK, key = ""
    Do ##class(%File).CreateDirectoryChain(folder)
    For {
        Set key = $order(keys(key))
        Quit:key=""
        Set to = ##class(%File).NormalizeFilename(key, folder), copy = ##class(%File).NormalizeFilename(key, from)
        If ##class(%File).Exists(to) {
            If '..SameFile(to, copy) {
                Set sc = $system.Status.AppendStatus(sc, $$$ERROR($$$GeneralError, to_" exists again: not restored"))
            }
            Continue
        }
        If '##class(%File).CopyFile(copy, to, 0, .rc) {
            Set sc = $system.Status.AppendStatus(sc, $$$ERROR($$$GeneralError, "Cannot copy back "_to_" (error "_$get(rc)_")"))
        }
    }
    Quit sc
}

/// The references read for the check
ClassMethod Finish(finding As isc.bytehunter.data.OrphanFinding, ByRef context)
{
    Kill ^||bh.r
}

}
