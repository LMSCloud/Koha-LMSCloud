/**
 * Staff record bookings list: the LMSCloud status filters, badges and
 * actions on the bookings table of bookings/list.pl.
 */

const dayjs = require("dayjs");

describe("LMSCloud record bookings list", () => {
    beforeEach(function () {
        cy.login();
        cy.title().should("eq", "Koha staff interface");
        cy.task("insertSampleBiblio", {
            item_count: 3,
            item_values: { bookable: 1 },
        }).as("biblio");
        cy.task("insertSamplePatron").as("objects");

        cy.get("@objects").then(function (objects) {
            const [new_item, cancelled_item, issued_item] = this.biblio.items;
            const future = {
                start_date: dayjs().add(3, "day").startOf("day").toISOString(),
                end_date: dayjs().add(5, "day").endOf("day").toISOString(),
            };
            cy.task("insertSampleBooking", {
                item: new_item,
                patron: objects.patron,
                ...future,
            });
            cy.task("insertSampleBooking", {
                item: cancelled_item,
                patron: objects.patron,
                ...future,
            }).then(({ booking }) =>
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
                })
            );
            cy.task("insertSampleBooking", {
                item: issued_item,
                patron: objects.patron,
                start_date: dayjs().startOf("day").toISOString(),
                end_date: dayjs().add(2, "day").endOf("day").toISOString(),
            }).then(() =>
                cy.task("apiPost", {
                    endpoint: "/api/v1/checkouts",
                    body: {
                        patron_id: objects.patron.patron_id,
                        item_id: issued_item.item_id,
                    },
                })
            );
        });
    });

    afterEach(function () {
        cy.visit("/cgi-bin/koha/mainpage.pl");
        cy.task("lmsDeleteSampleObjects", [this.biblio, this.objects]);
    });

    /**
     * Opens the bookings list of the sample record.
     */
    function visitList() {
        cy.get("@biblio").then(biblio =>
            cy.visit(
                `/cgi-bin/koha/bookings/list.pl?biblionumber=${biblio.biblio.biblio_id}`
            )
        );
    }

    /**
     * @param {Object} item
     * @returns {Cypress.Chainable<JQuery>} the bookings table row of an item
     */
    function rowOf(item) {
        return cy.get("#bookings_table tbody").contains("tr", item.external_id);
    }

    it("lists active bookings and includes cancelled ones on request", function () {
        const [new_item, cancelled_item, issued_item] = this.biblio.items;
        visitList();

        cy.get("#bookings_table tbody tr").should("have.length", 2);
        rowOf(new_item).find(".badge").should("have.text", "New");
        rowOf(issued_item).find(".badge").should("have.text", "Issued");

        cy.get("#filter-cancelled").click();
        cy.get("#bookings_table tbody tr").should("have.length", 3);
        rowOf(cancelled_item).find(".badge").should("contain", "Cancelled");
    });

    it("offers no checkout for an item that is not for loan", function () {
        const new_item = this.biblio.items[0];
        visitList();
        rowOf(new_item).find(".checkout-action").should("exist");

        cy.task("query", {
            sql: "UPDATE items SET notforloan = 1 WHERE itemnumber = ?",
            values: [new_item.item_id],
        });
        visitList();
        rowOf(new_item).find(".edit-action").should("exist");
        rowOf(new_item).find(".checkout-action").should("not.exist");
    });

    it("lists bookings whose period has ended", function () {
        const new_item = this.biblio.items[0];
        cy.task("insertSampleBooking", {
            item: new_item,
            patron: this.objects.patron,
            start_date: dayjs().subtract(6, "day").startOf("day").toISOString(),
            end_date: dayjs().subtract(4, "day").endOf("day").toISOString(),
        });
        visitList();

        cy.get("#bookings_table tbody tr").should("have.length", 3);
        cy.get("#bookings_table tbody")
            .find(`tr:contains("${new_item.external_id}")`)
            .should("have.length", 2);
    });

    it("offers the actions that fit each booking's status", function () {
        const [new_item, , issued_item] = this.biblio.items;
        visitList();

        rowOf(new_item).find(".edit-action").should("exist");
        rowOf(new_item).find(".cancel-action").should("exist");
        rowOf(new_item).find(".extend-action").should("not.exist");
        rowOf(issued_item).find(".extend-action").should("exist");
        rowOf(issued_item).find(".edit-action").should("not.exist");
    });

    it("opens the extend dialog for an issued booking", function () {
        const issued_item = this.biblio.items[2];
        visitList();

        rowOf(issued_item).find(".extend-action").click();
        cy.get("#extendBookingModal").should("be.visible");
    });

    it("keeps the booking length when it is moved on the timeline", function () {
        const new_item = this.biblio.items[0];
        visitList();
        cy.window().its("timeline").should("exist");

        cy.window().then(win => {
            const W = win as any;
            const item = W.timeline.itemsData
                .get()
                .find(i => i.group === new_item.item_id);
            // What vis passes after dragging by a week: the bar snapped to
            // whole browser-local days, the end on the next midnight
            const start = dayjs().add(10, "day").startOf("day");
            W.timeline.itemSet.options.onMove(
                {
                    ...item,
                    start: start.toDate(),
                    end: start.add(3, "day").toDate(),
                },
                () => {}
            );
        });

        cy.get(".booking-flatpickr-wrapper input.flatpickr-input")
            .first()
            .should(
                "have.value",
                `${dayjs().add(10, "day").format("YYYY-MM-DD")} to ${dayjs()
                    .add(12, "day")
                    .format("YYYY-MM-DD")}`
            );
    });

    it("shows current checkouts on the timeline and keeps bookings off them", function () {
        const issued_item = this.biblio.items[2];
        visitList();
        cy.window().its("timeline").should("exist");

        cy.get("#bookings-timeline .vis-item.checkout").should(
            "contain",
            "Checked out"
        );
        cy.window().then(win => {
            const W = win as any;
            const entries = W.timeline.itemsData.get();
            const checkout = entries.find(i => i.className === "checkout");
            expect(checkout.group).to.equal(issued_item.item_id);
            expect(checkout.editable).to.equal(false);

            // Without the issued booking, only the checkout is in the way
            W.timeline.itemsData.remove(
                entries
                    .filter(
                        i =>
                            i.group === issued_item.item_id &&
                            i.className !== "checkout"
                    )
                    .map(i => i.id)
            );
            let accepted = false;
            W.timeline.itemSet.options.onMoving(
                {
                    id: 0,
                    group: issued_item.item_id,
                    start: checkout.start,
                    end: checkout.end,
                },
                () => {
                    accepted = true;
                }
            );
            expect(accepted).to.equal(false);
        });
    });
});
