using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Penny.Backend.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class AddCapturedPurchaseSources : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<bool>(
                name: "split",
                schema: "penny",
                table: "captured_purchases",
                type: "boolean",
                nullable: false,
                defaultValue: false
            );

            migrationBuilder.CreateTable(
                name: "captured_purchase_sources",
                schema: "penny",
                columns: table => new
                {
                    user_id = table.Column<string>(type: "text", nullable: false, collation: "C"),
                    idempotency_key = table.Column<string>(
                        type: "text",
                        nullable: false,
                        collation: "C"
                    ),
                    purchase_id = table.Column<string>(
                        type: "text",
                        nullable: false,
                        collation: "C"
                    ),
                    source = table.Column<string>(type: "text", nullable: false, collation: "C"),
                    source_app = table.Column<string>(type: "text", nullable: true, collation: "C"),
                    merchant = table.Column<string>(type: "text", nullable: false, collation: "C"),
                    card = table.Column<string>(type: "text", nullable: true, collation: "C"),
                    captured_at = table.Column<DateTimeOffset>(
                        type: "timestamp with time zone",
                        nullable: false
                    ),
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_captured_purchase_sources", x => new
                    {
                        x.user_id,
                        x.idempotency_key,
                    });
                    table.CheckConstraint(
                        "ck_captured_purchase_sources_card",
                        "card IS NULL OR length(card) BETWEEN 1 AND 50"
                    );
                    table.CheckConstraint(
                        "ck_captured_purchase_sources_idempotency_key",
                        "length(idempotency_key) BETWEEN 1 AND 64"
                    );
                    table.CheckConstraint(
                        "ck_captured_purchase_sources_merchant",
                        "length(merchant) BETWEEN 1 AND 100"
                    );
                    table.CheckConstraint(
                        "ck_captured_purchase_sources_source",
                        "source IN ('apple_pay','wallet','wealthsimple','other')"
                    );
                    table.CheckConstraint(
                        "ck_captured_purchase_sources_source_app",
                        "source_app IS NULL OR (source = 'other' AND length(source_app) BETWEEN 1 AND 30)"
                    );
                    table.ForeignKey(
                        name: "FK_captured_purchase_sources_captured_purchases_purchase_id",
                        column: x => x.purchase_id,
                        principalSchema: "penny",
                        principalTable: "captured_purchases",
                        principalColumn: "id",
                        onDelete: ReferentialAction.Cascade
                    );
                    table.ForeignKey(
                        name: "FK_captured_purchase_sources_users_user_id",
                        column: x => x.user_id,
                        principalSchema: "penny",
                        principalTable: "users",
                        principalColumn: "id"
                    );
                }
            );

            migrationBuilder.CreateIndex(
                name: "IX_captured_purchase_sources_purchase_id",
                schema: "penny",
                table: "captured_purchase_sources",
                column: "purchase_id"
            );

            // Every item stored before contract 2.9.0 was one Apple Pay tap: it becomes that
            // item's only source, keeping its key, before the key leaves the item.
            migrationBuilder.Sql(
                """
                INSERT INTO penny.captured_purchase_sources
                    (user_id, idempotency_key, purchase_id, source, source_app, merchant, card, captured_at)
                SELECT user_id, idempotency_key, id, 'apple_pay', NULL, merchant, card, captured_at
                FROM penny.captured_purchases;
                """
            );

            migrationBuilder.DropIndex(
                name: "IX_captured_purchases_user_id_idempotency_key",
                schema: "penny",
                table: "captured_purchases"
            );

            migrationBuilder.DropCheckConstraint(
                name: "ck_captured_purchases_idempotency_key",
                schema: "penny",
                table: "captured_purchases"
            );

            migrationBuilder.DropColumn(
                name: "idempotency_key",
                schema: "penny",
                table: "captured_purchases"
            );
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropColumn(
                name: "split",
                schema: "penny",
                table: "captured_purchases"
            );

            migrationBuilder.AddColumn<string>(
                name: "idempotency_key",
                schema: "penny",
                table: "captured_purchases",
                type: "text",
                nullable: false,
                defaultValue: "",
                collation: "C"
            );

            // Each item takes back the key of its oldest source (a split item has one source).
            migrationBuilder.Sql(
                """
                UPDATE penny.captured_purchases AS item
                SET idempotency_key = (
                    SELECT source.idempotency_key
                    FROM penny.captured_purchase_sources AS source
                    WHERE source.purchase_id = item.id
                    ORDER BY source.captured_at, source.idempotency_key
                    LIMIT 1
                );
                """
            );

            migrationBuilder.DropTable(name: "captured_purchase_sources", schema: "penny");

            migrationBuilder.CreateIndex(
                name: "IX_captured_purchases_user_id_idempotency_key",
                schema: "penny",
                table: "captured_purchases",
                columns: new[] { "user_id", "idempotency_key" },
                unique: true
            );

            migrationBuilder.AddCheckConstraint(
                name: "ck_captured_purchases_idempotency_key",
                schema: "penny",
                table: "captured_purchases",
                sql: "length(idempotency_key) BETWEEN 1 AND 64"
            );
        }
    }
}
