/// History of the ID and stream counters in non-system databases, for the orphan scan's age proof:
/// an ID at or below a counter's value at time T existed at T. A scan adds a row only for a new
/// counter or one whose value changed, so the value at a time is the latest row at or before it.
/// <p>Not part of a snapshot: deleting a snapshot keeps its rows. Purge applies its own retention,
/// the CounterRetentionDays setting.
Class isc.bytehunter.data.CounterHistory Extends %Persistent
{

/// Database the counter is in
Property Database As %String(MAXLEN = 200) [ Required ];

/// Global reference of the counter, such as ^Pkg.ClsD or ^CacheStream
Property Location As %String(COLLATION = "EXACT", MAXLEN = 500) [ Required ];

/// id: the ID counter of a class. stream: the counter of a stream global.
Property Kind As %String(VALUELIST = ",id,stream,dicom") [ Required ];

/// Extent root class using the counter, empty for ^CacheStream
Property ClassName As %String(MAXLEN = 500);

/// A namespace that sees the counter in this database
Property Namespace As %String(MAXLEN = 200);

/// When the value was read
Property ReadAt As %TimeStamp [ Required ];

Property Value As %Integer [ Required ];

/// The scan that read it, for reference only: the row stays when the snapshot is deleted
Property Snapshot As %Integer;

Index LocationIdx On (Database, Location, ReadAt);

Index ReadAtIdx On ReadAt;

/// The highest ID known to have existed before <var>time</var>: the counter's value then, or a lower
/// value recorded since, when the counter was reset (%KillExtent) and IDs are handed out again.
/// "" when the history does not reach back to <var>time</var>.
ClassMethod ProvenBefore(database As %String, location As %String, time As %TimeStamp) As %String
{
    Set value = ..ValueAt(database, location, time)
    Quit:value="" ""
    &sql(SELECT MIN(Value) INTO :lowest FROM isc_bytehunter_data.CounterHistory
         WHERE Database = :database AND Location = :location AND ReadAt > :time)
    Quit:(SQLCODE=0)&&($get(lowest)'="")&&(lowest<value) lowest
    Quit value
}

/// The counter's value at <var>time</var>: from the latest row at or before it, "" when there is none
ClassMethod ValueAt(database As %String, location As %String, time As %TimeStamp) As %String
{
    &sql(SELECT TOP 1 Value INTO :value FROM isc_bytehunter_data.CounterHistory
         WHERE Database = :database AND Location = :location AND ReadAt <= :time ORDER BY ReadAt DESC)
    Quit $select(SQLCODE=0: value, 1: "")
}

/// latest(database, location) = value of every counter's latest row
ClassMethod Latest(Output latest)
{
    Kill latest
    // ordered by time within each counter, so the last row read wins
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT Database, Location, Value FROM isc_bytehunter_data.CounterHistory ORDER BY Database, Location, ReadAt")
    While rs.%Next() {
        Set latest(rs.Database, rs.Location) = rs.Value
    }
}

/// Delete rows older than <var>days</var> days, except the latest one of each counter before that:
/// it gives the value at the cutoff, and later on at any time after it. Returns the rows deleted.
ClassMethod Purge(days As %Integer) As %Integer
{
    Set cutoff = $zdatetime($horolog - days, 3), count = 0
    Set rs = ##class(isc.bytehunter.SQL).Exec("SELECT ID, Database, Location FROM isc_bytehunter_data.CounterHistory WHERE ReadAt < ? ORDER BY Database, Location, ReadAt DESC", cutoff)
    Set last = ""
    While rs.%Next() {
        Set counter = $listbuild(rs.Database, rs.Location)
        // the first row of each counter is its latest before the cutoff: keep it
        If counter '= last {
            Set last = counter
            Continue
        }
        Set:$$$ISOK(..%DeleteId(rs.ID)) count = count + 1
    }
    Quit count
}

}
