# Plan: deleting orphans (phase 2, "Byte Killer")

Status: step 1 done (0.14.0): the framework, deleted-class globals and `^OBJ.DSTIME`. Step 2 (interop) built in 0.16.0, step 3 (global streams) in 0.17.0, step 4 (file streams) in 0.18.0. Phase 1 ([orphans-plan.md](orphans-plan.md)) finds orphans and only reads.
This phase deletes them, on request, one finding at a time.

## Context

A customer wants to act on the findings: the orphans take real space (on the HealthShare test server
580 MB of streams of orphaned message bodies, 840,000 pending IRIS BI changes nothing processes).
Deleting is the first thing byte-hunter does that cannot be undone, so it is built around making a
mistake hard: off by default, a separate right, confirmed per finding, every candidate checked again
just before it goes, and a record of everything deleted.

## Requirements (agreed 2026-10-30)

- An explicit warning before deleting; the user types `yes` to confirm.
- Confirmed per finding (one line in the findings table), never in bulk.
- A progress indicator while deleting, with cancel.
- A deleted finding stays visible, marked *deleted*, until the next orphan scan replaces it.
- While deleting is possible the app is called **Byte Killer**, with its own icon (`web/byte-killer-icon.png`).
- The analyzers get deleting one at a time, each its own step and PR.

## Design decisions

1. **Off by default.** A setting `CleanupEnabled` (0 by default). With it off, byte-hunter stays the
   read-only Byte Hunter: no delete buttons, and the API refuses to delete. With it on, the dashboard
   becomes **Byte Killer**: the name in the top bar and the page title, the icon and the favicon, and a red
   accent on the top bar and the delete buttons, so it is obvious at a glance that this dashboard can delete.
   Turning it off again switches back; that is the "for a while".
2. **A separate right.** Deleting needs the resource `ByteHunter_Cleanup` with USE, on top of the
   `%Admin_Manage:USE` that looking needs. byte-hunter creates the resource on install, assigned to no
   role: an administrator gives it to the people who may delete. Without it the delete button is not
   shown and the API answers 403.
3. **Per finding, typed confirmation.** The finding's detail gets a *Delete…* button. It opens a dialog
   with what will be deleted (kind, target, database, number of orphans, size, how the age was proven,
   the confidence), the warning, and a field where the user types `yes`. The API requires the same
   `{"confirm": "yes"}`, so a script cannot delete by accident either. Only the orphans are deleted;
   the unproven ones are never touched. Only **high and medium** confidence findings can be deleted;
   low ones can be seen, not deleted (this can be widened later).
4. **Checked again, one by one.** A finding can be days old. Just before deleting each candidate, the
   analyzer checks it again with the same test the scan used (still no header, class still gone, global
   still the same size, file still unchanged, and so on). A candidate that no longer passes is skipped
   and counted as such; the deletion goes on with the next.
5. **The product's own delete where there is one.** Message bodies are deleted with `%DeleteId` of
   their class, which also deletes their embedded streams; globals and `^OBJ.DSTIME` nodes with `kill`.
   Nothing turns journaling off: the deletes are journaled like any other.
6. **A background job with progress.** Like the scans: one deletion at a time, its own lock, progress
   and cancel. Batches of candidates between progress updates; cancel stops after the current batch,
   and what was deleted until then stays deleted (and recorded).
7. **A record that outlives the scan.** A new table `data.Deletion` (finding, scan, analyzer, kind, target,
   namespace, database, user, start and end time, status, deleted, skipped, bytes, message) and the
   deleted keys in `^isc.bytehunter.Deleted(deletion, key) = bytes`. Orphan scans are purged after 90
   days; deletions are not purged with them (their own retention setting, `DeletionRetentionDays`,
   default 0 = keep). Each deletion is also written to the IRIS audit log as a user event, so it shows
   where administrators already look.
8. **Marked deleted until the next scan.** The finding shows a *deleted* tag with who, when, how many and
   how much, and its row is struck through. The tiles and the chart count deleted space apart from the
   space that is still reclaimable. The next scan no longer finds what was deleted, so the mark goes
   with the old scan.
9. **Check only.** The dialog can also run the checks without deleting: it then reports how many would
   be deleted and how many skipped. This is the dry run of the phase 1 outline, and a cheap way to see a
   finding is still valid before typing `yes`.
10. **Export first, by default.** Before a global or `^OBJ.DSTIME` node is killed, it is exported to a
   `.gof` file (`%Library.Global.Export`), so a mistake can be undone with an import. On by default, a
   checkbox in the dialog skips it. The folder is the setting `CleanupExportFolder` (by default an
   `exports` folder in byte-hunter's database folder); the file names carry the deletion's ID and the
   global, and the deletion record keeps the file. Checked on 2026-11-06: a whole global exports and imports
   back fine, but `Export` of a subscripted node such as `^OBJ.DSTIME("Pkg.Cls")` writes a file the import
   restores nothing from. So for `^OBJ.DSTIME` byte-hunter writes the node's entries itself, one line per
   node, with a restore method next to it. Message bodies and streams (steps 2 to 4) get their own way to
   keep a copy, decided in their step.

## Steps (one branch and PR each, go-ahead per step)

1. `feature/cleanup-framework` (done, 0.14.0), with the first two analyzers, both deleting whole nodes:
   - the setting, the resource, Byte Killer (name, icon), the deletion job, `data.Deletion`, the audit
     event, the API (`API.DeleteOrphans`), REST, the dialog, progress, the *deleted* mark;
   - **deleted-classes:** check the class is still gone and the global the same size, then kill the global.
   - **dstime:** check the class still has no cube (or still does not exist), then kill `^OBJ.DSTIME(class)`.
   - As built: `orphans.Cleaner` (lock `^isc.bytehunter.Deletion`, background job, batches, cancel); each analyzer
     lists the kinds it can delete (`DELETABLE`) and has `Verify`, `Export`, `Delete` and `Restore` class methods.
     The re-check of a deleted class's globals keeps the scan's group rule: when one global of the class changed,
     none goes. The audit event is created by the installer; `%SYS.Audit` rows are written with a short delay, and
     `TOP` with `ORDER BY UTCTimeStamp DESC` on it does not give the newest rows. Resource IDs are stored in lower
     case (`Security.Resources.Exists` handles that, `%OpenId` with the mixed-case name does not).
   - **Switching from the dashboard** (asked for on 2026-11-06): users with `ByteHunter_Cleanup` get a *Byte Killer…*
     button in the top bar; switching on shows *Welcome to the danger zone!* with the Byte Killer icon and a data-loss
     warning, and needs the typed `yes`; switching off needs no confirmation. Audited as `ByteHunter/Cleanup/Switch`.
   - **Audit rows show late:** `$system.Security.Audit` returns 1 at once, but the row is readable in `%SYS.Audit` only
     once IRIS writes its audit buffer (seen more than 30 seconds later). The deletion record keeps whether the event
     was written (`Audited`); the test checks that instead of the table.
   - **Test server (2026-11-06):** deleting and restoring `^OBJ.DSTIME` nodes and globals of deleted classes worked.
2. `feature/cleanup-interop` (0.16.0): message bodies without a header (`%DeleteId` per body, deleting their
   embedded streams with them), headers without a body, business processes without a session.
   - As built: deleted as `Ens.MessageHeader.Purge` does: `%DeleteId` on the concrete class, then
     `Ens.SearchTableBase.RemoveSearchTableEntries` for bodies. Kept (decided 2026-11-11): virtual documents
     (`Ens.VDoc.Interface`, `EnsLib.DICOM.Document`: shared segments, a raw export cannot restore them),
     classes with `ENSPURGE = 0`, and bodies holding a file stream (deleting them deletes the file). Processes
     included: a BPL process deletes its context and threads (its `%OnDelete`).
   - Check: a body still exists and is still of its class, and no header points to it, through the
     `MessageBodyId` index in every interop namespace that sees the extent (one per header database); a header
     still has no body; a process's session still has no headers.
   - Export: the object's own node, the global streams it holds (also in serial objects and collections), and
     for a BPL process its context and threads, staged (in `^isc.bytehunter.Export` until 0.17.0) and written 1,000 objects
     to a GOF file (`EXPORTBATCH`; the Cleaner now exports in batches and restores per file). Restore merges
     the nodes back under the same IDs, leaves nodes that exist again alone, and rebuilds the indexes for those
     IDs only (`%BuildIndices` with no purge and the ID as range). Search table entries are not restored.
   - Deleting one object that fails no longer stops the deletion: it is skipped with the error.
   - Test server (2026-12-02, 0.21.0): deletion #25, the 37,016 `HS.Message.XMLMessage` bodies of HSREGISTRY with their
     streams: none skipped, an export of 601.6 MB (the bodies' own data is 6.3 MB), under 2.5 minutes. The next
     scan (#34) no longer finds the bodies, nor their 582 MB of streams in `^HS.Message.XMLMessageS`.
   - Restore (found on the test server 2026-11-11: a restored finding stayed "deleted already"): a full restore marks the
     deletion `restored` (with time and user, audited), so its finding is deletable again and no longer
     counts as deleted on the Orphans tab. Restoring needs the right to delete, and is refused for checks,
     deletions without an export, and deletions restored already.
   - Test server (2026-11-11/12): deletion #4, 9 `HS.Message.IHE.XDSb.QueryRequest` bodies in HSREGISTRY, deleted and
     restored (then checked again: all 9 would go); deletion #8, 79,628 `HS.Message.Sync` bodies deleted with
     export in 65 s, none skipped. Not tested there yet (a demo server): a body with large streams, such as
     the 37,016 `HS.Message.XMLMessage` bodies holding 581.7 MB.
   - The progress text counts the orphans ("Deleting 39,812 of 79,628 (935677)"): the body ID alone was
     read as a count. The terminal writes a line per 5%; `Report.Deletion` shows how long it took.
3. `feature/cleanup-global-streams`: streams nothing refers to. Checking a stream again means reading all
   references again (minutes on a big instance), so this step needs its own design: probably re-reading the
   references once per deletion, not per stream.
   Design (2026-11-12, for the go-ahead):
   - **What:** *unreferenced-stream* findings only (high and medium, so `^CacheStream` too). *orphan-body-stream*
     is refused with a pointer to the body finding: those streams belong to bodies that still exist, and go
     with them when the bodies are deleted (step 2). Deleting them first would leave broken bodies.
   - **Check once per deletion, not per stream:** at the start, read the references again, with the scan's
     own code (`orphans.References`), in the namespaces that resolve the finding's stream global to the same
     database (`Analyzer:Seeing`; on the test server HSACCESS's `^Ens.MessageBodyS` is probably seen by HSACCESS alone, which read in
     about 2 s in the scan; HSREPOSITORY took about a minute). Stricter than the scan: a reference from an orphaned body
     counts as a reference too (the scan held those apart). If a namespace or some references for this global
     cannot be read, nothing of the finding goes.
   - **Then per stream:** it still exists, its stored size is still what the scan measured (a stream that
     changed is in use), and the fresh read has no reference to it. The window between the read and the
     delete is the deletion itself (seconds); a new reference to an old stream ID in that time is not
     realistic (nothing hands out existing stream IDs).
   - **Delete:** kill the stream's node (with its chunks) through the database's extended reference.
   - **Export:** the stream's node, staged and written as GOF, as for interop. Streams can be large (HSACCESS:
     845 streams, 1.1 GB), so a file is closed at 1,000 streams *or* about 100 MB, whichever comes first (new
     `EXPORTBYTES` parameter in the Cleaner).
   - **Staging moves to IRISTEMP** for all analyzers (`^IRIS.Temp.isc.bytehunter.Export`): staged exports no
     longer grow byte-hunter's own database or fill the journal (a 600 MB XMLMessage export would have done
     both). Restore reads exports of either name, so exports made with 0.14-0.16 still restore.
   - **Tests:** a test namespace with referenced, unreferenced, young and changed streams in a class stream
     global and in `^CacheStream`; one gets a reference after the scan and must stay; delete with export and
     restore; orphan-body-stream refused.
   - As built (0.17.0, go-ahead 2026-11-12): `GlobalStreams` deletes *unreferenced-stream*; `References:Check`
     re-reads once per deletion (without an analyzer: no progress, no orphan bodies held apart); `Finish`
     (new Cleaner hook) clears what the check read. The Cleaner closes an export file at `EXPORTBATCH`
     candidates or `EXPORTBYTES`. Staging, exporting and restoring are shared in `Analyzer` (`ExportNodes`,
     `RestoreNodes`, `Unpack`). GOF reads database blocks, so a namespace export of a global mapped to
     IRISTEMP is empty: the staging global is written and read through IRISTEMP's implied namespace
     (`^^dir`), and old files (global `^isc.bytehunter.Export`) are imported there too, never into
     byte-hunter's database.
   - Test server (2026-11-12, a demo server, so a check only): check #9 on HSACCESS's `^Ens.MessageBodyS` (the stream
     global of `EnsLib.AmazonHealthLake.POSTRequest`): all 845 streams, 1,137 MB, would be deleted, none
     skipped; 12 s including the fresh read of the references.
4. `feature/cleanup-file-streams` (0.18.0): stream files, same question as step 3.
   - As built (2026-11-12): *unreferenced-file* only. *orphan-body-file* is refused (the files belong to bodies
     that still exist, and step 2 keeps bodies holding a file stream), and so is *missing-file* (nothing to
     delete).
   - Check once per deletion: the references of every namespace are read again (`References:CheckFiles`): a
     file can be referenced by its path from any namespace, so a namespace that cannot be read, or file
     references some namespace could not read, stop the whole finding. References from orphaned bodies count.
     Then per file: it still exists, still has the size the scan measured, was still last changed before the
     cutoff, and no reference names it.
   - Export: the files are copied into a folder per batch (`deletion-N-n/`, 1,000 files or about 100 MB; new
     `EXPORTEXTENSION` parameter, "" for a folder), checked by size. Delete: `%File.Delete`. Restore copies
     them back and leaves a file that exists again alone; a restored file's modification time is the time of
     the restore, so the next scan sees it as too young to tell until the minimum age has passed.
   - Test server (2026-12-02, Windows): with a test class in USER (`BHTest.FileDoc`, three file streams, two orphaned, made 40
     days old with PowerShell): scan #35 found the 2 orphans and none unproven (the modification-time check works
     in local time, mixed-case names compared in lower case); deletion #26 deleted both with export, none skipped
     (2 min 56 s, mostly the fresh read of all 25 namespaces); the restore put both back. Restored files keep the
     lower-case name, which Windows does not mind.

Each step: tests on a test namespace where the right things are deleted and nothing else, then a test on
the test server, then the PR.

## Decided (2026-11-06)

- Export before deleting: on by default, with a checkbox to skip it.
- Only high and medium confidence findings can be deleted.
- Byte Killer: name, icon and red accents.

## Storage of the exports (0.19.0, decided 2026-11-28)

- **Folder in the dashboard:** the delete dialog shows the export folder, the free space on its disk and the size
  of the exports so far; *Change…* sets `CleanupExportFolder` (`Cleaner:SetExportFolder`: a full path that can be
  created and written to; needs the right; audited as `ByteHunter/Cleanup/Switch`).
- **Free space:** `CleanupExportMinFreeMB` (1024) is kept free on that disk. A deletion with export does not start
  when the finding's size and the reserve do not fit (`%File.GetDirectorySpace`); after every export file it stops
  when less than the reserve is left, removes that file and leaves its batch alone. A body's size does not count
  its streams, so the start check is a minimum.
- **Retention:** exports are kept. `DeleteExports` (API, `Report.DeleteExports` with a typed yes, *Delete exports…*
  in the finding's detail) deletes a deletion's `deletion-<id>-*` files and folders and marks it
  (`ExportsRemoved`, audited); a restore is refused after that. `CleanupExportRetentionDays` (0 = keep) lets the
  daily task do it; purging a deletion record (`DeletionRetentionDays`) deletes its exports too.
- **Sizes:** `Deletion.ExportBytes`, measured per file; `Report.Deletion`, `Report.Deletions` (with the total) and
  the finding's detail show them.
- Not tested: the stop half way (the free space cannot be steered in a test); the start check is.
- **Found on the test server (2026-12-01), fixed in 0.19.1:** the data classes have no Storage block, so IRIS stores the
  properties in declaration order. 0.19.0 declared the export fields after `ExportFolder`, which shifted every
  field after it: deletion records written before were read wrong (the export size showed the old *Deleted*
  count). 0.16.0 had done the same with *Restored*/*RestoredBy* before *Audited*. 0.19.1 declares the new
  fields at the end again, and `Deletion:UpgradeLayout` (from the installer, once) repairs records by their
  number of fields (24: 0.14-0.15, 29: 0.19.0) and fills in the export size of older deletions from their
  files. `tests.StorageLayout` pins the stored field order of every data class: new properties go at the end.

## Step 5: what Byte Killer keeps now (plan, 2026-12-01)

Steps 1-4 keep two kinds of message body: virtual documents, and bodies that hold a file stream. Both are kept
because an export of the body's own nodes could not put them back. On the test server (scan #30): 65 HL7 messages in HSEDGE1
and 2 EDIFACT documents, 0.018 MB; no bodies with file streams. Small there, but a production that purges with
`BodiesToo = 0` leaves every HL7 message behind with its segments, which is where the space is.

### How IRIS stores them (read in dev, IRIS for Health 2026.1)

- **HL7 and EDI (X12, EDIFACT, ASTM):** the document's node holds the IDs of its segments (`(id, "segs", n)`); the
  segments are in a shared global (`^EnsHL7.Segment`, `^EnsEDI.X12.Segment`, `^EnsEDI.EDIFACT.Segment`,
  `^EnsEDI.ASTM.Segment`), each with the documents that use it under subscript `0`. `%OnDelete` takes the document
  off each segment and kills a segment only when no document uses it. A segment can be shared (a copy of a message
  shares its unchanged segments).
- **Deleting one document can delete others:** `%OnDelete` also deletes the documents whose `OriginalDocId` is this
  one, its batch children (`ParentId`, recursively), and the batch parent when this child was handled individually
  and was its only child.
- **EDI XML:** the content is a stored XML DOM (`%storedContentRef`, see the `%xmlDOM` macro `xmlUserNodeName`);
  the documents that use it are listed under its user node, `("U", "refs", id)`, and `%OnDelete` kills the DOM
  when the last one goes. Shared like a segment, with its users in another place.
- **The batch columns differ per document type,** and the check for what else goes must follow them:

  | Class | `OriginalDocId` | `ParentId` | `HandledIndividually` | `ChildCount` |
  |---|---|---|---|---|
  | HL7 (`EnsLib.HL7.Message`) | yes | yes | yes | yes |
  | X12 (`EnsLib.EDI.X12.Document`) | yes | yes | yes | yes |
  | EDIFACT (`EnsLib.EDI.EDIFACT.Document`) | yes | yes | no | yes |
  | ASTM (`EnsLib.EDI.ASTM.Document`) | yes | no | no | no |

  So EDIFACT never deletes its batch parent with a child, and ASTM has no batches.
- **Segment IDs** come in two forms: `a,b` (two subscripts, HL7 and EDIFACT) and a plain number (one subscript,
  all types). A segment's node can have extension nodes below it besides its users under `0`.
- **DICOM:** the data sets and the pixel data are file streams; deleting the document deletes the files.

### Steps

**5a. HL7 and EDI documents** (`feature/cleanup-vdocs`)

- **Export per document:** its own node (with the segment list), and per segment the segment's node. For EDI XML,
  the content node.
- **Restore:** the document's node goes back under its ID. Per segment: when the segment still exists (another
  document uses it), only this document is added to its users; when it is gone, it comes back, with only the
  restored documents as its users (not the ones from the export, which may have gone since). Then the document's
  indexes are rebuilt for its ID, as in step 2. Search table entries are not restored (as in step 2).
- **What else goes:** before a document goes, the check works out everything its `%OnDelete` would delete with it
  (copies, batch children, the batch parent). All of those must be orphans of the same finding, or the document is
  skipped ("deleting it would also delete document N, which is not an orphan"). Those documents are exported with
  it, and recorded as deleted with it.
- **Framework:** the Cleaner learns that deleting one candidate can delete others, so it records them instead of
  skipping them later as "gone already".
- **Size:** the scan counts a document's own node only. The finding's notes say that its segments are shared and
  freed only when no other document uses them.

- **As built (0.20.0):** `Interop.VDOCFAMILIES` lists the classes and their segment globals (EDI XML: ""). The check
  (`CheckDocument`, `Cascade`) follows the batch columns each type has, checks the headers of every document of
  the batch, and skips a document that would take a non-orphan with it. Segments and the XML DOM are *shared*
  nodes in the export (`$lb(reference, "", "", "shared", users, prefix)`); `Analyzer:RestoreNodes` puts a shared
  node back only when it is gone, with just the restored users, and otherwise adds them. `Delete` reports the
  documents that went with it (`context("deleted with", key)`); the Cleaner records them as deleted, with the
  other key as fourth element, and skips them later. Tested with HL7 (`tests.CleanupVDocs`): a clone sharing
  segments with a referenced message, a message with its own segments, a batch of four, and a copy with a header
  (`OriginalDocId`) that keeps its original. Not tested: X12, EDIFACT, ASTM and EDI XML (the same code, other
  globals and columns).
- **Test server (2026-12-02):** check #18 and deletion #19: all 65 HL7 messages of HSEDGE1, none skipped, an export of
  0.342 MB (with their segments; the messages' own data is 0.018 MB). Deletion #21: the 2 EDIFACT documents of
  HSEDGE1 deleted and restored; the restored documents come out whole (`OutputToString`), segment IDs in the
  `a,b` form included. X12, ASTM and EDI XML not tried yet.

**5b. Bodies that hold a file stream** (`feature/cleanup-body-files`)

- **Export:** the body's nodes in a GOF file, as in step 2, and copies of its files, as in step 4, together in one
  folder per batch.
- **Restore:** the nodes go back, and each file is copied back to the path the stream points to; a file that exists
  again is left alone.
- *orphan-body-file* findings stay refused, with a new reason: their files go with their bodies.
- **As built (0.21.0):** `Interop:Stream` adds a file stream as a `file` node (its path); an interop export is now a
  folder per batch (`EXPORTEXTENSION` ""), with `nodes.gof` and `files/` (copies named `<n>-<file name>`, checked by
  size). `Analyzer:RestoreNodes` hands the file entries back (`files`), and `Interop:RestoreBatch` copies them back to
  their paths; an export from before 0.21.0 (a `.gof` file) still restores. A body whose file is missing stays,
  with the reason. Tested in dev (`tests.CleanupInterop`: an `Ens.StreamContainer` with a file stream, deleted and
  restored); not on the test server, which has no file streams. On the test server (2026-12-02) the new export folders were written and
  restored (deletions #22 and #23, 9 QueryRequest bodies); that showed `%File.Exists` is true for a folder on
  Windows, so `Cleaner:ExportSize` gave 0 for a folder there: it now checks for a folder first, and counts the
  folders below it (`files/`) too.

**DICOM stays kept.** Its data sets and pixel data are several file streams per document, with their own clean-up
in `%OnDelete`. It is worth doing only once a server has orphaned DICOM documents.

### Decided (2026-12-01)

1. 5a first, then 5b. DICOM later, when there is an example (perhaps at the customer).
2. A document whose deletion would also delete a document that is not an orphan is skipped, with the reason; the
   rest of the finding goes.

## Deletions seen from other findings (0.22.0)

- A deletion belongs to the finding it was started from. `Cleaner:DeletedElsewhere` (in each finding of
  `API:GetOrphanFindings`, as `deletedElsewhere`) adds what other real deletions (not checks, not restored)
  started after the finding's scan removed of it:
  - the same namespace, kind and target, from another scan's finding: counted from the deletion's recorded keys
    (on the test server deletion #19 from scan #30, not shown in scan #33 before);
  - for *orphan-body-stream* and *orphan-body-file*: a deletion of message bodies in the same namespace; counted by
    checking which of the finding's streams or files no longer exist (on the test server deletion #25 of the XMLMessage bodies
    and scan #30's 582 MB in `^HS.Message.XMLMessageS`).
- The dashboard counts that space as deleted (the *Deleted* tile, *Reclaimable*, the chart), tags the row
  *deleted* or *partly deleted*, and says which deletion did it in the finding's detail.
- Tested in `tests.CleanupStreams.TestDeletedElsewhere` (two scans, a body deleted from the second, restored).
- Test server (2026-12-02): scan #30's 582 MB of `^HS.Message.XMLMessageS` shows as gone with deletion #25 of the bodies.
  A deletion from another scan has no case there now (deletions #19 and #21 were restored, so they count as none).

## Step 6: DICOM documents (2026-12-02)

Read in the DICOM demo (container `iris`, `dicombsninjector`) and tried in dev:

- **What a DICOM document is:** its own node (`^EnsLib.DICOM.DocumentD`, with the CommandSet and MutableDataSet as
  serial objects), the data of those two in `^EnsDICOM.Data(Key)` (unless `AsLocal`), the MutableDataSet's PixelData
  as a file, and a FixedDataSet: its own persistent object (`^EnsLib.DICOM.FixedDataSetD`) whose data set is a file.
- **What `%OnDelete` deletes:** both `^EnsDICOM.Data` keys (`Clear()`), the FixedDataSet with its file, and the
  PixelData file.
- **Shared:** a shallow clone (`%ConstructClone(0)`) shares all of it with the original: deleting the clone deletes the
  original's FixedDataSet, file and data (tried in dev). IRIS keeps no list of users. A deep clone shares nothing.
- **Plan:** the export holds the document's node and PixelData file (as in 5b), the FixedDataSet with its file, and the
  two `^EnsDICOM.Data` nodes. Every other DICOM document that uses the same FixedDataSet or key must be an orphan of
  the same finding, or the document stays, with the reason. A part two deleted documents share is restored once.
- **Tests:** documents made in code (a document built with `SetValueAt`, written as a DICOM file, read back with
  `CreateFromDicomFile`), so the repo holds no DICOM images; real files (the 18 in DicomBSNInjector's `shared/dicom`,
  mounted as `/shared` in the demo) for a check by hand.
- **Found on the way:** documents built in memory and never saved leave their data in `^EnsDICOM.Data`. A possible
  new kind of orphan for later.
- **As built (0.24.0):** `EnsLib.DICOM.Document` is in `Interop.VDOCFAMILIES` as "dicom"; `CheckDicom` and
  `DicomParts` add the FixedDataSet (an object, with its file) and the `^EnsDICOM.Data` nodes to the document's own
  nodes, and find the documents that share any of them (SQL on `FixedDataSet`, `MutableDataSet__Key`,
  `CommandSet__Key`). A file that is already gone does not stop a DICOM document (its `%OnDelete` clears stale file
  pointers itself): the second of two clones deleted in different batches. A file two documents of one export share
  is copied back once.
- **Tested:** `tests.CleanupDicom` (an orphan with its own data; a shallow clone of a referenced document, kept; an
  orphan with its shallow clone, both deleted and restored; values pad to an even length, so they are compared with
  what they read before). By hand in dev with a real file (`d1I00001.dcm` from DicomBSNInjector): the orphan found,
  deleted with an export of 264 KB (the 262 KB of pixel data in it), restored with the same sizes and tags.

## Step 7: DICOM data without a document (0.25.0, 2026-12-09)

- **Why:** documents built in memory and never saved leave their data in `^EnsDICOM.Data(Key)`. Measured at the
  customer with a read-only line: on one system 438 of 147,326 keys not referenced, on another all 18,144.
- **Counter history:** `collect.Classes` adds the `^EnsDICOM.Data` counter (its top node, kind `dicom`) to the counters
  the sizing scan records per database.
- **Scan:** its own analyzer, `dicom-data` (`orphans.DicomData`; first built into interop, split off while testing on
  the test server so it shows up in the Analyzer choice and can run alone), judges each database that keeps `^EnsDICOM.Data`, with the references of every interop
  namespace that keeps it there (`DicomKeys`: every persistent class with a stored property whose type is a DICOM data
  object, `EnsLib.DICOM.Util.Data`, read through its `<property>__Key` column; DICOM documents among them). A key no
  reference names and at or below the counter's value at the cutoff is an orphan of *dicom-data-without-document*
  (high); one above it is unproven. A database whose references could not all be read is not judged (noted).
- **Deleting:** the references are read again once per deletion (`DicomDataReady`); per key: it still exists, still has
  its size, and nothing refers to it. The key's node is exported and killed; restored like any node.
- **Tested:** `tests.CleanupDicom.TestDicomData` (an old leak, an orphan; a young one, unproven; deleted and restored).
  The DICOM tests need IRIS for Health (plain IRIS has neither `EnsLib.DICOM` nor `EnsLib.HL7`); they skip with a
  message on plain IRIS. The dev setup builds IRIS for Health by default since this change.
- **To count by hand** (read-only, in a namespace with DICOM documents), from before the scan could:

  ```
  kill r set rs=##class(%SQL.Statement).%ExecDirect(,"SELECT MutableDataSet__Key AS M, CommandSet__Key AS C FROM EnsLib_DICOM.Document") while rs.%Next() { set:rs.M'="" r(rs.M)="" set:rs.C'="" r(rs.C)="" } set (c,u)=0,n="" for { set n=$order(^EnsDICOM.Data(n)) quit:n=""  set c=c+1 set:'$data(r(n)) u=u+1 } write c," keys, ",u," not referenced by a document of this namespace, counter at ",$get(^EnsDICOM.Data),!
  ```


## Review fixes (0.25.1, 2026-12-09)

From a code review by another agent, judged and fixed:

- **Staging, one process at a time:** a restore did not take the deletion lock, so a restore and a deletion (or two
  restores) could empty and fill each other's staging global, and an export could hold the wrong data before its
  originals were deleted. `Analyzer:Stage` now locks the staging global (in IRISTEMP, so also across byte-hunter
  installs in more than one namespace) for each stage, write and import; `Unstage` gives it back, and the Cleaner
  gives it back after every deletion and every restored file, also when an analyzer stopped with an error.
- **Mapping changed since the scan:** before deleting, global streams, interop bodies, headers and processes and DICOM
  data check that the namespace still maps them to the finding's database (`Analyzer:Moved`); otherwise the deletion
  would act on another database, where the scan's age proof does not hold. Scan again in that case.
- **DeepSee change entries:** restoring `^OBJ.DSTIME(class)` puts back only the entries that are not there now
  (`Analyzer:MergeMissing`); an entry written since the deletion keeps its newer value.
- **A restore that failed in part can be tried again:** export files put back already are skipped
  (`^isc.bytehunter.Restored(deletion, file)`), and in the others a node or file that is back already, the same as in
  the export (`Analyzer:Same`, `SameFile`), counts as restored instead of as "exists again".
- **Tested:** `tests.CleanupStreams` (TestStagingLock, TestMappingChanged, TestRestoreNodesAgain, TestRestoreAgain,
  TestSameAndMergeMissing).
- **A deleted class's global that exists again (0.25.2):** restoring imported the whole global over it, overwriting
  the nodes and ID counter of a class created again since. Now a global that is there again is imported into IRISTEMP
  first (under the staging lock) and compared: the same data counts as restored, other data is refused and left
  alone. Tested in `tests.Cleanup.TestRestoreRecreatedGlobal`.
- **A deleted class comes back whole or not at all (0.25.3):** the check above ran per global, so a refused data
  global still let its absent index global come back, with entries for the old objects next to the new data.
  `Analyzer:Preflight` now runs once before a restore puts back anything; for deleted classes it compares every
  global of the deletion that exists again, and refuses the whole restore when one differs ("Nothing was restored").
- **A retry takes nothing for granted (0.25.4):** a global restored by a first try that then failed in part may
  have changed or gone again before the retry. Every try now checks and restores all export files again: what is gone
  is put back, what is the same counts as restored, other data refuses the restore. The per-file marker of 0.25.1
  (`^isc.bytehunter.Restored`) is no longer used; every restore path is safe to run again. Tested in
  `tests.Cleanup.TestRestoreAgainAfterChange` and `TestRestoreAgainAfterGone`.

## Last review round (0.26.0, 2026-12-09)

Nine findings from a full review, judged before building; five fixed:

- **Streams in lists and arrays of serial objects were not read** (P1). The reference reader followed streams in a
  class's own properties and in a serial property one level down, and skipped the rest without a note. HealthShare
  has such classes: `HS.Message.IHE.XDSb.ProvideAndRegisterRequest.Documents` is a list of
  `HS.Message.IHE.XDSb.Document`, which holds the document (`Body`, in `^HS.Message.IHE.XDSb.DocumentS`), and about
  30 more (XCA, XDS-I, RMU, Push, ebXML). Those streams looked unreferenced, also to the check before deleting. Now the
  whole serial column is read (a list of them is one column, an array a child table) and unpacked by the serial
  classes' storage positions, at any depth (`References:SerialGraph`, `Decode`). A stream in a serial is stored as its
  bare ID, in the serial's stream global or the property's LOCATION; a `%Stream.Object` one counts in both that
  global and `^CacheStream`. What cannot be unpacked (an array inside a serial object, a serial without default
  storage) leaves those stream globals not judged, with a note in the scan. Deleting such a body was already right:
  its export walks the objects themselves.
  On a HealthShare 2025.1.1 test server this was real: deletion #16 (2026-12-01, before the fix) deleted 34 streams of
  `^HS.Message.IHE.XDSb.DocumentS` in HSBUS that messages still held. Restored with 0.26.0, they were no longer a
  finding; one in HSCONSUMER that 0.25 also called an orphan was not either. The other stream deletions of that day
  held up: restored and scanned again, `^Ens.MessageBodyS` in HSACCESS (#12) and `MIMEAttachmentS` in HSBUS (#14)
  came back as the same findings, and `^HS.Push.DocumentRepositoryS` (#17, exports gone) belongs only to a
  persistent class. A scan of all 26 namespaces left no stream global unjudged.
- **A fetch error ended a reference read as if it were complete** (P1): `While rs.%Next()` stops on an error too.
  Every reader of references, headers, DICOM sharers, batches and stream properties now fetches with `Fetch(rs)`,
  which throws on an error: the stream globals of that query are not judged, a check before deleting stops.
- **A deletion whose process died stayed "running"** (P2), so it could not be restored. `Cleaner:Reconcile` marks
  such deletions failed (their process gone, or no deletion holding the lock), before a restore, deleting exports,
  the purges and `GetDeletion`. The record is read before the lock is checked, so one that just started is not taken
  for stale.
- **A candidate was recorded only after it was deleted** (P2): it is recorded as "deleting" first, and a restore puts
  "deleting" ones back too (safe, as every restore path can run again).
- **The deletion purge dropped records whose exports could not be deleted** (P2): the record now stays.

Also: `RestoreDeletion` returned OK as `"1 "` (two OK statuses appended), so a caller comparing it to 1 took
success for failure; it now returns a plain 1.

Left as they are, known limits:

- **A counter reset that does not show** in the readings: `%KillExtent` and the counter climbing back past its old
  value between two daily readings. The age proof for stream globals and DICOM data then takes new IDs for old; the
  references are still read again just before deleting.
- **Exports deleted while a restore reads them:** the restore fails in part, and cannot be completed, since the
  exports were deleted on purpose.
- **An orphan scan deleted while one of its findings is being deleted:** the deletion stops early; it deletes less,
  never the wrong thing.
- **A restore interrupted in the middle of one node:** a retry reports that node as "exists again", visibly.
