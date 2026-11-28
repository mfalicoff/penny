using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Penny.Backend.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class AllowAnyHomeCurrency : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropCheckConstraint(
                name: "ck_ledgers_currency",
                schema: "penny",
                table: "ledgers"
            );

            migrationBuilder.AddCheckConstraint(
                name: "ck_ledgers_currency",
                schema: "penny",
                table: "ledgers",
                sql: "currency ~ '^[A-Z]{3}$'"
            );
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropCheckConstraint(
                name: "ck_ledgers_currency",
                schema: "penny",
                table: "ledgers"
            );

            migrationBuilder.AddCheckConstraint(
                name: "ck_ledgers_currency",
                schema: "penny",
                table: "ledgers",
                sql: "currency IN ('CAD','USD','EUR','GBP')"
            );
        }
    }
}
