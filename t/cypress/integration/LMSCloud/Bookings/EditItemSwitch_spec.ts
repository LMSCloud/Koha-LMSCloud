/**
 * Editing a booking: switching to an item that is booked within the chosen
 * period says so right away and doesn't send the update.
 */

const dayjs = require("dayjs");

describe("LMSCloud booking edit with another item", () => {
    beforeEach(function () {
        cy.login();
        cy.title().should("eq", "Koha staff interface");
        cy.task("insertSampleBiblio", {
            item_count: 2,
            item_values: { bookable: 1 },
        }).as("biblio");
        cy.task("insertSamplePatron").as("objects");
        cy.task("insertSamplePatron").as("other");

        cy.get("@other").then(function (other) {
            const [own_item, taken_item] = this.biblio.items;
            cy.task("insertSampleBooking", {
                item: own_item,
                patron: this.objects.patron,
                start_date: dayjs().add(10, "day").startOf("day").toISOString(),
                end_date: dayjs().add(12, "day").endOf("day").toISOString(),
            }).then(({ booking }) =>
                cy.wrap(booking.booking_id).as("booking_id")
            );
            cy.task("insertSampleBooking", {
                item: taken_item,
                patron: other.patron,
                start_date: dayjs().add(11, "day").startOf("day").toISOString(),
                end_date: dayjs().add(13, "day").endOf("day").toISOString(),
            });
        });
    });

    afterEach(function () {
        cy.visit("/cgi-bin/koha/mainpage.pl");
        cy.task("lmsDeleteSampleObjects", [
            this.biblio,
            this.objects,
            this.other,
        ]);
    });

    it("reports the conflict and doesn't submit", function () {
        const taken_item = this.biblio.items[1];
        cy.intercept("PUT", `**/api/v1/bookings/${this.booking_id}`).as(
            "update"
        );
        cy.visit(
            `/cgi-bin/koha/bookings/list.pl?biblionumber=${this.biblio.biblio.biblio_id}`
        );

        cy.intercept("GET", "**/booking_availability*").as("availability");

        cy.get(`button.edit-action[data-booking="${this.booking_id}"]`)
            .first()
            .click();
        // The selects flicker while the edit loads: wait until the booking's
        // availability is in and its own item is selected
        cy.wait("@availability");
        cy.get("#booking_item_id")
            .closest(".v-select")
            .should("not.have.class", "vs--disabled")
            .find(".vs__selected")
            .should("contain", this.biblio.items[0].external_id);
        cy.get("#booking_item_id").type(taken_item.external_id);
        cy.get("#booking_item_id")
            .closest(".v-select")
            .contains(".vs__dropdown-option", taken_item.external_id)
            .click();
        cy.get("#booking_item_id")
            .closest(".v-select")
            .should("contain", taken_item.external_id);

        cy.contains(
            "The selected item is not available for the whole booking period"
        ).should("exist");

        cy.get("button[form=form-booking]").click({ force: true });
        cy.contains(
            "The selected item is not available for the whole booking period"
        ).should("exist");
        cy.get("@update.all").should("have.length", 0);
    });
});
