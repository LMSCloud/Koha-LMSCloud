/**
 * Booking additional fields in the staff booking modal on the record pages,
 * which include the modal through the catalogue toolbar, and in the
 * bookings tables.
 */

const dayjs = require("dayjs");

describe("LMSCloud booking additional fields on record pages", () => {
    beforeEach(function () {
        cy.login();
        cy.title().should("eq", "Koha staff interface");
        const field_name = `Cypress note ${Date.now()}`;
        cy.wrap(field_name).as("field_name");
        cy.task("query", {
            sql: "INSERT INTO additional_fields (tablename, name) VALUES ('bookings', ?)",
            values: [field_name],
        }).then(result => cy.wrap(result.insertId).as("field_id"));
        cy.task("insertSampleBiblio", {
            item_count: 1,
            item_values: { bookable: 1 },
        }).as("biblio");
        cy.task("insertSamplePatron").as("objects");

        cy.get("@objects").then(function (objects) {
            cy.task("insertSampleBooking", {
                item: this.biblio.items[0],
                patron: objects.patron,
                start_date: dayjs().add(3, "day").startOf("day").toISOString(),
                end_date: dayjs().add(5, "day").endOf("day").toISOString(),
            }).then(({ booking }) => {
                cy.wrap(booking.booking_id).as("booking_id");
                cy.task("apiPut", {
                    endpoint: `/api/v1/bookings/${booking.booking_id}`,
                    body: {
                        biblio_id: booking.biblio_id,
                        item_id: booking.item_id,
                        patron_id: booking.patron_id,
                        pickup_library_id: booking.pickup_library_id,
                        start_date: booking.start_date,
                        end_date: booking.end_date,
                        extended_attributes: [
                            { field_id: this.field_id, value: "seminar" },
                        ],
                    },
                });
            });
        });
    });

    afterEach(function () {
        cy.visit("/cgi-bin/koha/mainpage.pl");
        cy.task("query", {
            sql: "DELETE FROM additional_fields WHERE id = ?",
            values: [this.field_id],
        });
        cy.task("lmsDeleteSampleObjects", [this.biblio, this.objects]);
    });

    it("keeps the field values when a booking is edited from the bookings list", function () {
        cy.intercept("PUT", `**/api/v1/bookings/${this.booking_id}`).as(
            "update"
        );
        cy.visit(
            `/cgi-bin/koha/bookings/list.pl?biblionumber=${this.biblio.biblio.biblio_id}`
        );

        cy.get(`button.edit-action[data-booking="${this.booking_id}"]`)
            .first()
            .click();
        cy.get(`#extended_attribute_${this.field_id}`).should(
            "have.value",
            "seminar"
        );
        cy.get("button[form=form-booking]")
            .should("not.be.disabled")
            .click({ force: true });

        cy.wait("@update")
            .its("request.body.extended_attributes")
            .should("deep.include", {
                field_id: this.field_id,
                value: "seminar",
            });
    });

    it("shows the fields when placing a booking from the record", function () {
        cy.visit(
            `/cgi-bin/koha/catalogue/detail.pl?biblionumber=${this.biblio.biblio.biblio_id}`
        );

        cy.get("[data-booking-modal]").first().click();
        cy.get(`#extended_attribute_${this.field_id}`).should("exist");
    });

    it("names the fields in the bookings table without the field types API", function () {
        // The API needs manage_additional_fields; the table must not depend on it
        cy.intercept("GET", "**/api/v1/extended_attribute_types*").as("types");
        cy.visit(
            `/cgi-bin/koha/members/moremember.pl?borrowernumber=${this.objects.patron.patron_id}#bookings_panel`
        );

        cy.get("#bookings_table tbody").should(
            "contain",
            `${this.field_name}: seminar`
        );
        cy.get("@types.all").should("have.length", 0);
    });

    it("shows the field values in the record's bookings table", function () {
        cy.visit(
            `/cgi-bin/koha/bookings/list.pl?biblionumber=${this.biblio.biblio.biblio_id}`
        );

        cy.get("#bookings_table thead").should("contain", "Additional fields");
        cy.get("#bookings_table tbody").should(
            "contain",
            `${this.field_name}: seminar`
        );
    });

    it("shows the holding library and the field values in bookings to collect", function () {
        const item = this.biblio.items[0];
        cy.task("query", {
            sql: "SELECT branchname FROM branches WHERE branchcode = (SELECT holdingbranch FROM items WHERE itemnumber = ?)",
            values: [item.item_id],
        }).then(([library]) => {
            cy.visit("/cgi-bin/koha/circ/pendingbookings.pl?library=");

            cy.get("#bookingst thead")
                .should("contain", "Holding library")
                .and("contain", "Additional fields");
            cy.get("#bookingst tbody")
                .contains("tr", item.external_id)
                .should("contain", library.branchname)
                .and("contain", `${this.field_name}: seminar`);
        });
    });
});
