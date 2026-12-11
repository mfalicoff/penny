namespace Penny.Backend.Persistence.Schema;

public static class DatabaseSchema
{
    public const int PostgresMajor = 18;
    public const long MigrationLock = 0x50454E4E59;

    // The official pgvector image (PostgreSQL 18.7 with pgvector 1.0.0, Debian trixie),
    // pinned by its multi-platform index digest; Compose uses the same reference.
    public const string Image =
        "docker.io/pgvector/pgvector:1.0.0-pg18-trixie@sha256:63e9cea029fb69c2afb405eadc3e39e40d0619028d7745d203c04fd3352d3f2d";
}
