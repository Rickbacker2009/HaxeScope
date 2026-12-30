package haxescope.resources;

/** Duplicate-analysis categories; similarity is intentionally not a content-duplicate claim. **/
enum ResourceDuplicateClassification
{
    RegistrationDuplicate;
    KeyCollision;
    ContentDuplicate;
    SimilarityGroup;
}
