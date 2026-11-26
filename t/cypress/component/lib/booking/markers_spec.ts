import {
    getBookingMarkersForDate,
    getDateFeedbackMessage,
    getDayDetailsItemMarkers,
    getLoanBoundaryLabel,
} from "@koha-vue/lib/booking/markers.js";

// Regression coverage for a live bug: getDateFeedbackMessage used to
// re-derive leadDays/trailDays/maxPeriod from a raw circulation-rule
// object, always falling back to bare issuelength for maxPeriod and
// ignoring the active dateRangeConstraint mode (e.g.
// issuelength_with_renewals, which adds renewalsallowed*renewalperiod
// on top). That understated maxPeriod, and because the "exceeds
// maximum booking period" check runs before the marker-based reasons
// in getDisabledReason, it could report the wrong reason entirely -
// masking a genuine trail-period conflict behind a bogus "exceeds
// maximum booking period (5 days)" when the real effective period was
// 30. The caller must now pass the already-derived effective values
// (see BookingPeriodStep.vue's onDayHover, which reads them from
// bufferConfig - itself built via extractBookingConfiguration/
// toEffectiveRules, the same pipeline createDisableFunction uses).

describe("getDateFeedbackMessage - effective maxPeriod", () => {
    // Pin today before the fixtures so the past-date guard does not win.
    beforeEach(() => {
        cy.clock(new Date("2026-09-15T12:00:00Z").getTime(), ["Date"]);
    });

    it("reports the trail-conflict reason, not a bogus max-period one, when maxPeriod is comfortably larger than the candidate range", () => {
        // issuelength=5, renewalsallowed=5, renewalperiod=5 -> effective
        // maxPeriod=30 (issuelength_with_renewals). Candidate end is only
        // 9 days after start, nowhere near 30 - but createDisableFunction
        // still disabled it, because its trail window would conflict
        // with another booking's lead-tagged window.
        const feedback = getDateFeedbackMessage(new Date(2026, 9, 9), {
            isDisabled: true,
            selectedDateRange: ["2026-09-30"],
            leadDays: 2,
            trailDays: 3,
            maxPeriod: 30,
            unavailableByDate: {},
            holidays: [],
        });

        expect(feedback).to.not.equal(null);
        expect(feedback.message).to.equal(
            "Cannot select: trail period (3 days after return) conflicts with an existing booking"
        );
        expect(feedback.message).to.not.contain(
            "exceeds maximum booking period"
        );
    });

    it("still reports exceeding the maximum booking period when the candidate genuinely does", () => {
        const feedback = getDateFeedbackMessage(new Date(2026, 9, 31), {
            isDisabled: true,
            selectedDateRange: ["2026-09-30"],
            leadDays: 2,
            trailDays: 3,
            maxPeriod: 30,
            unavailableByDate: {},
            holidays: [],
        });

        expect(feedback).to.not.equal(null);
        expect(feedback.message).to.equal(
            "Cannot select: exceeds maximum booking period (30 days)"
        );
    });

    it("reports the maximum booking period from the first day after anchor + maxPeriod", () => {
        const context = {
            isDisabled: true,
            selectedDateRange: ["2026-09-30"],
            maxPeriod: 3,
            unavailableByDate: { "2026-10-03": { 1: ["booking"] } },
            holidays: [],
        };

        expect(
            getDateFeedbackMessage(new Date(2026, 9, 4), context).message
        ).to.equal("Cannot select: exceeds maximum booking period (3 days)");
        expect(
            getDateFeedbackMessage(new Date(2026, 9, 3), context).message
        ).to.not.contain("exceeds maximum booking period");
    });

    it("defaults maxPeriod/leadDays/trailDays to 0 when the caller omits them, rather than throwing", () => {
        const feedback = getDateFeedbackMessage(new Date(2026, 9, 9), {
            isDisabled: true,
            selectedDateRange: ["2026-09-30"],
            unavailableByDate: {},
            holidays: [],
        });

        expect(feedback).to.not.equal(null);
        expect(feedback.message).to.equal(
            "Cannot select: conflicts with an existing booking"
        );
    });
});

describe("getDateFeedbackMessage - lead time from today", () => {
    beforeEach(() => {
        cy.clock(new Date("2026-09-15T12:00:00Z").getTime(), ["Date"]);
    });

    it("counts only open days, so a closed day moves the earliest start", () => {
        // bookings_lead_period=2, today=Sep 15, closed Sep 16 → the open
        // days are Sep 17 and 18, so Sep 17 is still inside the lead time.
        const feedback = getDateFeedbackMessage(new Date("2026-09-17"), {
            isDisabled: true,
            selectedDateRange: [],
            leadDays: 2,
            unavailableByDate: {},
            holidays: ["2026-09-16"],
        });

        expect(feedback).to.not.equal(null);
        expect(feedback.message).to.equal(
            "Cannot select: insufficient lead time (2 days required before start)"
        );
    });
});

describe("getDayDetailsItemMarkers", () => {
    const items = [
        { item_id: 1, external_id: "BC1" },
        { item_id: 2, external_id: "BC2" },
        { item_id: 3, external_id: "BC3" },
    ];

    it("lists an item booked and checked out on the same day once", () => {
        // An issued booking and its own checkout
        const unavailableByDate = {
            "2026-12-09": { 1: ["booking", "checkout"], 2: ["checkout"] },
        };
        const markers = getBookingMarkersForDate(
            unavailableByDate,
            "2026-12-09",
            items
        );

        const details = getDayDetailsItemMarkers(markers, [1, 2, 3]);

        expect(details.map(m => m.item)).to.deep.equal(["1", "2"]);
    });

    it("never counts more items than are in scope", () => {
        const unavailableByDate = {
            "2026-12-09": {
                1: ["booking", "checkout"],
                2: ["booking", "checkout"],
                3: ["booking"],
            },
        };
        const markers = getBookingMarkersForDate(
            unavailableByDate,
            "2026-12-09",
            items
        );

        expect(getDayDetailsItemMarkers(markers, [1, 2])).to.have.length(2);
    });

    it("leaves out buffer and holiday markers", () => {
        const markers = [
            { type: "lead", item: "1" },
            { type: "holiday", item: "2" },
            { type: "booked", item: "3" },
        ];

        expect(
            getDayDetailsItemMarkers(markers, ["1", "2", "3"]).map(m => m.item)
        ).to.deep.equal(["3"]);
    });
});

describe("getLoanBoundaryLabel", () => {
    const rules = [{ issuelength: 14, renewalperiod: 7, renewalsallowed: 2 }];
    const start = "2026-12-01";

    it("names the end of the loan and of each renewal", () => {
        expect(getLoanBoundaryLabel("2026-12-15", start, rules)).to.equal(
            "End of the loan period"
        );
        expect(getLoanBoundaryLabel("2026-12-22", start, rules)).to.equal(
            "End of the loan period with one renewal"
        );
        expect(getLoanBoundaryLabel("2026-12-29", start, rules)).to.equal(
            "End of the loan period with 2 renewals"
        );
    });

    it("leaves other days and missing rules alone", () => {
        expect(getLoanBoundaryLabel("2026-12-16", start, rules)).to.equal(null);
        expect(getLoanBoundaryLabel("2027-01-05", start, rules)).to.equal(null);
        expect(getLoanBoundaryLabel("2026-12-15", start, null)).to.equal(null);
    });

    it("is what the hint says while the end date is picked", () => {
        const feedback = getDateFeedbackMessage(new Date(2026, 11, 15), {
            isDisabled: false,
            selectedDateRange: [new Date(2026, 11, 1)],
            circulationRules: rules,
        });
        expect(feedback).to.deep.equal({
            message: "End of the loan period",
            variant: "info",
        });
    });
});
