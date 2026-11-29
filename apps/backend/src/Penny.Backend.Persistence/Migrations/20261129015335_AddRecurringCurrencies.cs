using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace Penny.Backend.Persistence.Migrations
{
    /// <inheritdoc />
    public partial class AddRecurringCurrencies : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<long>(
                name: "original_amount",
                schema: "penny",
                table: "ledger_recurring",
                type: "bigint",
                nullable: true
            );

            migrationBuilder.AddColumn<string>(
                name: "original_currency",
                schema: "penny",
                table: "ledger_recurring",
                type: "text",
                nullable: true,
                collation: "C"
            );

            migrationBuilder.AddColumn<string>(
                name: "rate",
                schema: "penny",
                table: "ledger_recurring",
                type: "text",
                nullable: true,
                collation: "C"
            );

            migrationBuilder.AddCheckConstraint(
                name: "ck_ledger_recurring_foreign",
                schema: "penny",
                table: "ledger_recurring",
                sql: "(original_amount IS NULL) = (original_currency IS NULL) AND (original_currency IS NULL) = (rate IS NULL)"
            );

            migrationBuilder.AddCheckConstraint(
                name: "ck_ledger_recurring_original_amount",
                schema: "penny",
                table: "ledger_recurring",
                sql: "original_amount IS NULL OR original_amount BETWEEN 1 AND 99999999999"
            );

            migrationBuilder.AddCheckConstraint(
                name: "ck_ledger_recurring_original_currency",
                schema: "penny",
                table: "ledger_recurring",
                sql: "original_currency IS NULL OR original_currency ~ '^[A-Z]{3}$'"
            );

            migrationBuilder.AddCheckConstraint(
                name: "ck_ledger_recurring_rate",
                schema: "penny",
                table: "ledger_recurring",
                sql: "rate IS NULL OR (rate ~ '^(0|[1-9][0-9]{0,8})([.][0-9]{0,7}[1-9])?$' AND rate ~ '[1-9]')"
            );
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropCheckConstraint(
                name: "ck_ledger_recurring_foreign",
                schema: "penny",
                table: "ledger_recurring"
            );

            migrationBuilder.DropCheckConstraint(
                name: "ck_ledger_recurring_original_amount",
                schema: "penny",
                table: "ledger_recurring"
            );

            migrationBuilder.DropCheckConstraint(
                name: "ck_ledger_recurring_original_currency",
                schema: "penny",
                table: "ledger_recurring"
            );

            migrationBuilder.DropCheckConstraint(
                name: "ck_ledger_recurring_rate",
                schema: "penny",
                table: "ledger_recurring"
            );

            migrationBuilder.DropColumn(
                name: "original_amount",
                schema: "penny",
                table: "ledger_recurring"
            );

            migrationBuilder.DropColumn(
                name: "original_currency",
                schema: "penny",
                table: "ledger_recurring"
            );

            migrationBuilder.DropColumn(name: "rate", schema: "penny", table: "ledger_recurring");
        }
    }
}
