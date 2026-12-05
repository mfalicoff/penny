using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Penny.Backend.Persistence.Migrations;

/// <inheritdoc />
public partial class AddQuotasAndSharedRateLimits : Migration
{
    /// <inheritdoc />
    protected override void Up(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.CreateTable(
            name: "account_usage",
            schema: "penny",
            columns: table => new
            {
                user_id = table.Column<string>(type: "text", nullable: false, collation: "C"),
                month = table.Column<DateOnly>(type: "date", nullable: false),
                resource = table.Column<string>(type: "text", nullable: false, collation: "C"),
                amount = table.Column<long>(type: "bigint", nullable: false),
            },
            constraints: table =>
            {
                table.PrimaryKey("PK_account_usage", x => new
                {
                    x.user_id,
                    x.month,
                    x.resource,
                });
                table.CheckConstraint("ck_account_usage_amount", "amount >= 0");
                table.CheckConstraint("ck_account_usage_month", "EXTRACT(DAY FROM month) = 1");
                table.CheckConstraint(
                    "ck_account_usage_resource",
                    "resource IN ('ocr','embeddings')"
                );
                table.ForeignKey(
                    name: "FK_account_usage_users_user_id",
                    column: x => x.user_id,
                    principalSchema: "penny",
                    principalTable: "users",
                    principalColumn: "id",
                    onDelete: ReferentialAction.Cascade
                );
            }
        );

        migrationBuilder.CreateTable(
            name: "rate_limit_windows",
            schema: "penny",
            columns: table => new
            {
                policy = table.Column<string>(type: "text", nullable: false, collation: "C"),
                partition_hash = table.Column<string>(
                    type: "text",
                    nullable: false,
                    collation: "C"
                ),
                window_start = table.Column<DateTimeOffset>(
                    type: "timestamp with time zone",
                    nullable: false
                ),
                hits = table.Column<long>(type: "bigint", nullable: false),
                expires_at = table.Column<DateTimeOffset>(
                    type: "timestamp with time zone",
                    nullable: false
                ),
            },
            constraints: table =>
            {
                table.PrimaryKey("PK_rate_limit_windows", x => new
                {
                    x.policy,
                    x.partition_hash,
                    x.window_start,
                });
                table.CheckConstraint("ck_rate_limit_windows_expiry", "expires_at > window_start");
                table.CheckConstraint("ck_rate_limit_windows_hits", "hits >= 1");
                table.CheckConstraint(
                    "ck_rate_limit_windows_partition_hash",
                    "partition_hash ~ '^[0-9a-f]{64}$'"
                );
                table.CheckConstraint(
                    "ck_rate_limit_windows_policy",
                    "policy ~ '^[a-z][a-z-]{0,39}$'"
                );
            }
        );

        migrationBuilder.CreateIndex(
            name: "IX_account_usage_month_resource_amount",
            schema: "penny",
            table: "account_usage",
            columns: new[] { "month", "resource", "amount" }
        );

        migrationBuilder.CreateIndex(
            name: "IX_rate_limit_windows_expires_at",
            schema: "penny",
            table: "rate_limit_windows",
            column: "expires_at"
        );
    }

    /// <inheritdoc />
    protected override void Down(MigrationBuilder migrationBuilder)
    {
        migrationBuilder.DropTable(name: "account_usage", schema: "penny");

        migrationBuilder.DropTable(name: "rate_limit_windows", schema: "penny");
    }
}
