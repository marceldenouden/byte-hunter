/// A global of a system database as a group of namespaces sees it, stored once per snapshot
/// instead of once per namespace. Namespaces see a system database in a few different ways
/// (%SYS sees all of IRISSYS, other namespaces only its ^% globals), so each distinct view is a
/// <b>Variant</b>; NamespaceDatabase.SharedVariant says which variant a namespace sees.
/// See isc.bytehunter.Collector.ShareDatabase, and the isc_bytehunter_data.EffectiveNamespaceGlobal
/// view through which the queries read a namespace's globals.
Class isc.bytehunter.data.SharedGlobal Extends %Persistent
{

Property Snapshot As isc.bytehunter.data.Snapshot [ Required ];

Property Database As %String(MAXLEN = 200) [ Required ];

/// 1, 2, ...: one per distinct view of the database in this snapshot
Property Variant As %Integer [ Required ];

/// Global name without the leading ^
Property GlobalName As %String(COLLATION = "EXACT", MAXLEN = 500) [ Required ];

Property AllocatedMB As %Numeric(SCALE = 3);

Property UsedMB As %Numeric(SCALE = 3);

/// Extent root class that stores data in this global, "" when unknown
Property ClassName As %String(MAXLEN = 500);

/// Number of classes that store data in this global
Property ClassCount As %Integer;

/// See isc.bytehunter.Categorizer
Property Category As %String(MAXLEN = 100);

Property IsSystem As %Boolean;

/// Global is split over databases by subscript level mapping
Property SubscriptMapped As %Boolean;

Index SnapshotIdx On Snapshot;

Index SnapshotDbIdx On (Snapshot, Database, Variant);

Index CategoryIdx On Category [ Type = bitmap ];


}
