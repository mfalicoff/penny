namespace Penny.Backend.AppHost;

// The local Grafana stack, each image pinned by its multi-platform index digest. Update the
// tag and the digest together.
public static class ObservabilityImages
{
    public static readonly PinnedImage Alloy = new(
        "docker.io",
        "grafana/alloy",
        "v1.22.1",
        "74a1164f67d9ca7aa08e2d83cbe757bfcc1347376f89b90ac41ab1b668881ee9"
    );

    public static readonly PinnedImage Loki = new(
        "docker.io",
        "grafana/loki",
        "3.7.11",
        "4c86f2ad5003304c8da84d29da2279b04eb999d716f8089c88e4fa4a44b0781e"
    );

    public static readonly PinnedImage Tempo = new(
        "docker.io",
        "grafana/tempo",
        "3.1.2",
        "9864b014568ad47fb5e8aab0a7b177c93fd4c0de73d80b2d7375a17cf0b0a731"
    );

    public static readonly PinnedImage Prometheus = new(
        "docker.io",
        "prom/prometheus",
        "v3.16.0",
        "e04987641b57704f408e31f6373ba4138ecf27cb4a165d24aabb6c38fddd0f06"
    );

    public static readonly PinnedImage Grafana = new(
        "docker.io",
        "grafana/grafana",
        "13.4.0",
        "0dcf4655bb133fe9f477dadc16c89b28d3da234b4598221ea693c391ac0d68b2"
    );
}
