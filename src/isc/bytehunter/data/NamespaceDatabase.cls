/// A database as seen from a namespace: its roles and how much of it the namespace sees
Class isc.bytehunter.data.NamespaceDatabase Extends %Persistent
{

Property Snapshot As isc.bytehunter.data.Snapshot [ Required ];

Property Namespace As %String(MAXLEN = 200) [ Required ];

Property Database As %String(MAXLEN = 200) [ Required ];

/// Comma separated: globals, routines, library, sysglobals, temp, mapped
Property Roles As %String(MAXLEN = 200);

Property IsSystem As %Boolean;

/// Globals in this database visible from the namespace
Property GlobalCount As %Integer;

Property AllocatedMB As %Numeric(SCALE = 3);

Property UsedMB As %Numeric(SCALE = 3);

/// The variant of isc.bytehunter.data.SharedGlobal that holds the globals the namespace sees in
/// this database; NamespaceGlobal then has no rows for this namespace and database.
/// 0 when the globals are in NamespaceGlobal, empty for snapshots taken before 0.5.0.
Property SharedVariant As %Integer [ InitialExpression = 0 ];

Index SnapshotIdx On Snapshot;

Index SnapshotNsIdx On (Snapshot, Namespace);

}
