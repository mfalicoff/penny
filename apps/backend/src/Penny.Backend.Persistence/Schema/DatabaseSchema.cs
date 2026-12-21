namespace Penny.Backend.Persistence.Schema;

public static class DatabaseSchema
{
    // The bundled image runs the newest supported major; the older one stays supported so
    // servers can move at their own pace (docs/self-hosting/operations.md#upgrade-postgresql).
    public const int MinimumPostgresMajor = 18;
    public const int MaximumPostgresMajor = 19;
    public const long MigrationLock = 0x50454E4E59;

    public static bool SupportsPostgres(Version version) =>
        version.Major is >= MinimumPostgresMajor and <= MaximumPostgresMajor;

    // The official pgvector image (PostgreSQL 19.0 with pgvector 0.8.7, Debian trixie),
    // pinned by its multi-platform index digest; Compose uses the same reference.
    public const string Image =
        "docker.io/pgvector/pgvector:0.8.7-pg19-trixie@sha256:ace863afa68a13560603dc7366fad0adb4f5ddd0a21c8f06418195f32e03fa08";
}
