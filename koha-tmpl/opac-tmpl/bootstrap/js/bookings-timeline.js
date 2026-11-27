(() => {
    // Timeline item styles
    const TIMELINE_STYLES = {
        checkout:
            "background-color: var(--bookings-timeline-bg-checkout); color: var(--bookings-timeline-text-checkout); font-weight: bold;",
    };

    function processBookingsData(
        loggedInUser,
        bookings,
        bookableItems,
        checkouts = []
    ) {
        const visSetItems = new vis.DataSet([
            { id: 0, content: __("Record level") },
            ...bookableItems.map(bookableItem => ({
                id: bookableItem.itemnumber,
                content: __("Item %s").format(bookableItem.barcode),
            })),
        ]);

        // Process bookings
        const bookingItems = bookings.map(booking => {
            // An issued booking is still current; only cancelled and completed
            // ones are struck through
            const isActive = ["new", "pending", "active", "issued"].includes(
                booking.status
            );
            const patronContent = `${__("Booked by")}: ${loggedInUser == booking.patron_id ? __("You") : __("Another patron")}`;
            return {
                id: booking.booking_id,
                booking: booking.booking_id,
                patron: booking.patron_id,
                pickup_library: booking.pickup_library_id,
                start: dayjs(booking.start_date).toDate(),
                end: dayjs(booking.end_date).toDate(),
                extended_attributes: booking.extended_attributes,
                content: !isActive ? `<s>${patronContent}</s>` : patronContent,
                type: "range",
                group: booking.item_id ?? 0,
                // Your own booking can be cancelled from the timeline, not
                // moved: the OPAC has no way to update a booking
                editable:
                    loggedInUser == booking.patron_id
                        ? {
                              remove: true,
                              updateTime: false,
                              updateGroup: false,
                          }
                        : false,
            };
        });

        // Process checkouts
        const checkoutItems = checkouts.map(checkout => {
            const patronContent = `${__("Checked out to")}: ${loggedInUser == checkout.patron_id ? __("You") : __("Another patron")}`;

            return {
                id: `checkout-${checkout.item_id}-${checkout.checkout_date}`,
                content: `<span class="checkout-label font-weight-bold">${patronContent}</span>`,
                start: dayjs(checkout.checkout_date).toDate(),
                end: checkout.due_date
                    ? dayjs(checkout.due_date).toDate()
                    : dayjs().add(1, "year").toDate(),
                type: "range",
                group: checkout.item_id,
                className: "checkout",
                style: TIMELINE_STYLES.checkout,
                editable: false,
            };
        });

        const visSetBookings = new vis.DataSet([
            ...bookingItems,
            ...checkoutItems,
        ]);

        return { visSetItems, visSetBookings };
    }

    function createTempModalTrigger(bookingId, modalId) {
        const tempButton = document.createElement("button");
        tempButton.setAttribute("data-booking", bookingId);
        tempButton.setAttribute("data-bs-toggle", "modal");
        tempButton.setAttribute("data-bs-target", `#${modalId}`);
        tempButton.style.display = "none";
        document.body.appendChild(tempButton);

        // Trigger the modal using the button
        tempButton.click();

        // Clean up the temporary button
        setTimeout(() => {
            if (document.body.contains(tempButton)) {
                document.body.removeChild(tempButton);
            }
        }, 100);
    }

    function handleOnRemove(item, callback) {
        const cancelBookingModal =
            document.getElementById("cancelBookingModal");
        if (!cancelBookingModal) {
            return;
        }

        // Create and trigger the modal using a temporary button
        createTempModalTrigger(item.id, "cancelBookingModal");

        const modalHideHandler = function () {
            if (cancel_success) {
                cancel_success = 0;
                callback(item);
            } else {
                callback(null);
            }
            $("#cancelBookingModal").off("hidden.bs.modal", modalHideHandler);
        };

        $("#cancelBookingModal").on("hidden.bs.modal", modalHideHandler);
    }

    function initBookingsTimeline({
        containerId,
        loadingIndicatorId,
        loggedInUser,
        bookings,
        bookableItems,
        checkouts = [],
        visTimelineOptions,
    }) {
        const container = document.getElementById(containerId);
        const loadingIndicator = document.getElementById(loadingIndicatorId);
        const { visSetItems, visSetBookings } = processBookingsData(
            loggedInUser,
            bookings,
            bookableItems,
            checkouts
        );

        // Open on the bookings: from yesterday to the last booking or
        // checkout, at least three weeks and at most three months wide.
        // Without a window vis fit the view to the first days and drew the
        // bars outside it unpositioned at the left edge
        const windowStart = dayjs().subtract(1, "day").startOf("day");
        const lastEnd = visSetBookings
            .get()
            .map(item => dayjs(item.end))
            .reduce(
                (latest, end) => (end.isAfter(latest) ? end : latest),
                windowStart.add(21, "day")
            );
        const maxEnd = windowStart.add(3, "month");
        const windowEnd = (lastEnd.isAfter(maxEnd) ? maxEnd : lastEnd).add(
            1,
            "day"
        );

        let bookingsTimeline;
        const bookingsTimelineOptions = {
            stack: true,
            editable: false,
            verticalScroll: true,
            orientation: {
                axis: "both",
                item: "top",
            },
            timeAxis: { scale: "day", step: 1 },
            dataAttributes: ["booking"],
            autoResize: false,
            onInitialDrawComplete: () => {
                // hide spinner after initialization is complete
                loadingIndicator?.classList.replace("d-flex", "d-none");
                // Set here rather than as start/end options: with those, vis
                // skips its initial fit and never reports the draw complete
                bookingsTimeline?.setWindow(
                    windowStart.toDate(),
                    windowEnd.toDate(),
                    { animation: false }
                );
            },
            onRemove: handleOnRemove,
            ...visTimelineOptions,
        };

        bookingsTimeline = new vis.Timeline(
            container,
            visSetBookings,
            visSetItems,
            bookingsTimelineOptions
        );

        return bookingsTimeline;
    }

    function BookingsTimeline({
        containerId = "bookings-timeline",
        loadingIndicatorId = "bookings-timeline-loading",
        loggedInUser,
        bookings,
        bookableItems,
        checkouts = [],
        visTimelineOptions = {},
    }) {
        return {
            init: () => {
                if (
                    !containerId ||
                    !loadingIndicatorId ||
                    !loggedInUser ||
                    !bookings ||
                    !bookableItems
                ) {
                    console.debug(
                        "Missing required parameters for BookingsTimeline"
                    );
                }

                return initBookingsTimeline({
                    containerId,
                    loadingIndicatorId,
                    loggedInUser,
                    bookings,
                    bookableItems,
                    checkouts,
                    visTimelineOptions,
                });
            },
        };
    }

    window["BookingsTimeline"] = BookingsTimeline;
})();
