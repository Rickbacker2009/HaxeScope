package haxescope.resources;

/** HaxeScope observation state. None of these values asserts framework disposal or a leak. **/
enum ResourceObservationStatus
{
    Observed;
    NotObserved;
    PotentiallyStale;
}
