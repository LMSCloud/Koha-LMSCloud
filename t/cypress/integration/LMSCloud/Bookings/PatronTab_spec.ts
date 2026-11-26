/**
 * The patron's bookings tab: cancelled bookings stay hidden until
 * "Include cancelled" is chosen.
 */

const dayjs = require("dayjs");

describe("LMSCloud patron bookings tab", () => {
    beforeEach(function () {
        cy.login();
        cy.title().should("eq", "Koha staff interface");
        cy.task("insertSampleBiblio", {
            item_count: 2,
            item_values: { bookable: 1 },
        }).as("biblio");
        cy.task("insertSamplePatron").as("objects");

        cy.get("@objects").then(function (objects) {
            const [active_item, cancelled_item] = this.biblio.items;
            const future = {
                start_date: dayjs().add(3, "day").startOf("day").toISOString(),
                end_date: dayjs().add(5, "day").endOf("day").toISOString(),
            };
            cy.task("insertSampleBooking", {
                item: active_item,
                patron: objects.patron,
                ...future,
            }).then(({ booking }) =>
                cy.wrap(booking.booking_id).as("active_id")
            );
            cy.task("insertSampleBooking", {
                item: cancelled_item,
                patron: objects.patron,
                ...future,
            }).then(({ booking }) => {
                cy.wrap(booking.booking_id).as("cancelled_id");
                cy.task("apiPut", {
                    endpoint: `/api/v1/bookings/${booking.booking_id}`,
                    body: {
                        biblio_id: booking.biblio_id,
                        item_id: booking.item_id,
                        patron_id: booking.patron_id,
                        pickup_library_id: booking.pickup_library_id,
                        start_date: booking.start_date,
                        end_date: booking.end_date,
                        status: "cancelled",
                    },
                });
            });
        });
    });

    afterEach(function () {
        cy.visit("/cgi-bin/koha/mainpage.pl");
        cy.task("lmsDeleteSampleObjects", [this.biblio, this.objects]);
    });

    it("hides cancelled bookings until they are included", function () {
        cy.intercept("GET", "**/api/v1/bookings*").as("bookings");
        cy.visit(
            `/cgi-bin/koha/members/moremember.pl?borrowernumber=${this.objects.patron.patron_id}#bookings_panel`
        );
        cy.wait("@bookings");

        cy.get("#bookings_table tbody").should(
            "contain",
            `(${this.active_id})`
        );
        cy.get("#bookings_table tbody").should(
            "not.contain",
            `(${this.cancelled_id})`
        );

        cy.get("#filter-cancelled").click();
        cy.wait("@bookings");
        cy.get("#bookings_table tbody").should(
            "contain",
            `(${this.cancelled_id})`
        );
    });
});
