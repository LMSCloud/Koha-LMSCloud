/* global __ escape_str $date AdditionalFields */

/**
 * Shared rendering helpers for the patron and biblio bookings tables,
 * keeping the actions and display consistent across the two displays.
 */
window.BookingsTable = (function () {
    "use strict";

    /**
     * Render the booking status as a coloured badge
     *
     * @param {Object} row - The booking row as returned by the bookings API
     * @returns {string} - Badge markup
     */
    function statusBadge(row) {
        const statusMap = {
            new: () => __("New"),
            cancelled: () =>
                [__("Cancelled"), row.cancellation_reason]
                    .filter(Boolean)
                    .join(": "),
            issued: () => __("Issued"),
            completed: () => __("Completed"),
        };

        const classMap = {
            new: "bg-success",
            cancelled: "bg-secondary",
            issued: "bg-info",
            completed: "bg-secondary",
        };

        const statusText = statusMap[row.status]
            ? statusMap[row.status]()
            : __("Unknown");

        const badgeClass = classMap[row.status] || "bg-secondary";

        return `<span class="badge rounded-pill ${badgeClass}">${statusText}</span>`;
    }

    /**
     * The checkout that collected this booking, or null; the item's current
     * checkout may belong to somebody else when a stale issued booking
     * lingers, and must not be displayed or extended as if it were linked
     *
     * @param {Object} row - The booking row as returned by the bookings API
     * @returns {Object|null} - The linked checkout, null when there is none
     */
    function linkedCheckout(row) {
        const checkout = row.item?.checkout;
        return checkout && checkout.booking_id === row.booking_id
            ? checkout
            : null;
    }

    /**
     * Render the Item column; for issued bookings additionally show the
     * checkout due date and a link to the checkout record
     *
     * Requires the 'item.checkout' embed on the API request.
     *
     * @param {Object} row - The booking row as returned by the bookings API
     * @returns {string|null} - Item cell markup, null when no item is assigned
     */
    function itemContent(row) {
        if (!row.item) {
            return null;
        }

        let content = "%s (%s)".format(
            escape_str(row.item.external_id),
            escape_str(row.booking_id)
        );

        const checkout = linkedCheckout(row);
        if (row.status === "issued" && checkout) {
            content +=
                '<br/><span class="booking_due_date">%s <a href="/cgi-bin/koha/circ/circulation.pl?borrowernumber=%s">%s</a></span>'.format(
                    __("Due:"),
                    encodeURIComponent(row.patron_id),
                    escape_str($date(checkout.due_date))
                );
        }

        return content;
    }

    /**
     * The booking's additional field values in the shape the booking modal
     * reads from its trigger's data-extended_attributes attribute
     *
     * @param {Object} row - The booking row as returned by the bookings API
     * @returns {string} - JSON list of { field_id, value }, escaped for use
     *   in a double-quoted HTML attribute
     */
    function extendedAttributesData(row) {
        const values = (row.extended_attributes || [])
            .filter(attr => attr && attr.record_id == row.booking_id)
            .map(attr => ({ field_id: attr.field_id, value: attr.value }));
        return JSON.stringify(values)
            .replace(/&/g, "&amp;")
            .replace(/"/g, "&quot;")
            .replace(/</g, "&lt;")
            .replace(/>/g, "&gt;");
    }

    /**
     * Render the Actions column: Edit, Cancel, Checkout and Extend gated on
     * booking status and the logged in user's permissions
     *
     * @param {Object} row - The booking row as returned by the bookings API
     * @returns {string} - Action buttons markup
     */
    function actionsContent(row) {
        const permissions = (window.Koha && window.Koha.permissions) || {};
        let actions = "";

        if (row.status === "new") {
            if (permissions.CAN_user_circulate_manage_bookings) {
                actions += `
                    <button type="button" class="btn btn-default btn-xs edit-action"
                        data-booking-modal
                        data-booking="%s"
                        data-biblionumber="%s"
                        data-itemnumber="%s"
                        data-patron="%s"
                        data-pickup_library="%s"
                        data-start_date="%s"
                        data-end_date="%s"
                        data-item_type_id="%s"
                        data-extended_attributes="%s"
                    >
                        <i class="fa fa-pencil" aria-hidden="true"></i> %s
                    </button>
                `.format(
                    escape_str(row.booking_id),
                    escape_str(row.biblio_id),
                    escape_str(row.item_id),
                    escape_str(row.patron_id),
                    escape_str(row.pickup_library_id),
                    escape_str(row.start_date),
                    escape_str(row.end_date),
                    escape_str(row.item?.item_type_id),
                    extendedAttributesData(row),
                    __("Edit")
                );
                actions += `
                    <button type="button" class="btn btn-default btn-xs cancel-action"
                        data-bs-toggle="modal"
                        data-bs-target="#cancelBookingModal"
                        data-booking="%s"
                    >
                        <i class="fa fa-trash" aria-hidden="true"></i> %s
                    </button>
                `.format(escape_str(row.booking_id), __("Cancel"));
            }

            // An item that is not for loan (itself or by its item type)
            // can't be checked out, so don't offer it
            if (
                permissions.CAN_user_circulate_circulate_remaining_permissions &&
                row.item &&
                !Number(row.item.effective_not_for_loan_status)
            ) {
                const csrf_token = document
                    .querySelector('meta[name="csrf-token"]')
                    ?.getAttribute("content");
                actions += `
                    <form name="booking-checkout" method="post" action="/cgi-bin/koha/circ/circulation.pl?borrowernumber=%s">
                        <input type="hidden" name="csrf_token" value="${csrf_token}" />
                        <input type="hidden" name="op" value="cud-checkout"/>
                        <input type="hidden" name="borrowernumber" value="%s"/>
                        <input type="hidden" name="barcode" value="%s"/>
                        <input type="hidden" name="duedatespec" value="%s"/>
                        <button class="btn btn-default btn-xs checkout-action" type="submit">
                           <i class="fa fa-check-circle" aria-hidden="true"></i> %s
                        </button>
                    </form>
                `.format(
                    escape_str(row.patron_id),
                    escape_str(row.patron_id),
                    escape_str(row.item.external_id),
                    escape_str(row.end_date),
                    __("Checkout")
                );
            }
        }

        if (row.status === "issued") {
            const checkout = linkedCheckout(row);

            // Extending is a staff authorised renewal of the linked checkout,
            // so it requires both the circulate permission and a checkout
            if (
                permissions.CAN_user_circulate_circulate_remaining_permissions &&
                checkout
            ) {
                actions += `
                    <button type="button" class="btn btn-default btn-xs extend-action"
                        data-bs-toggle="modal"
                        data-bs-target="#extendBookingModal"
                        data-booking="%s"
                        data-checkout_id="%s"
                        data-item_id="%s"
                        data-end_date="%s"
                        data-due_date="%s"
                    >
                        <i class="fa fa-calendar-plus" aria-hidden="true"></i> %s
                    </button>
                `.format(
                    escape_str(row.booking_id),
                    escape_str(checkout.checkout_id),
                    escape_str(row.item_id),
                    escape_str(row.end_date),
                    escape_str(checkout.due_date),
                    __("Extend")
                );
            }
        }

        return actions;
    }

    /**
     * Highlight new bookings whose collection window has opened (table-info)
     * or passed entirely without collection (table-warning)
     *
     * @param {Object} row - The booking row as returned by the bookings API
     * @param {HTMLElement} node - The tr node for the row
     * @returns {void}
     */
    function highlightRow(row, node) {
        if (row.status !== "new") {
            return;
        }

        const now = new Date();
        if (new Date(row.end_date) < now) {
            node.classList.add("table-warning");
        } else if (new Date(row.start_date) < now) {
            node.classList.add("table-info");
        }
    }

    /**
     * Render the booking's additional field values
     *
     * Requires the 'extended_attributes' embed on the API request.
     *
     * @param {Object} row - The booking row as returned by the bookings API
     * @param {Object} fieldTypes - Booking additional field definitions, as
     *   returned by AdditionalFields.fetchAndProcessExtendedAttributes
     * @param {Object} authorisedValues - Authorised value descriptions by
     *   category, as returned by AdditionalFields.fetchAndProcessAuthorizedValues
     * @returns {string} - One line per field that has a value
     */
    function additionalFieldsContent(row, fieldTypes, authorisedValues) {
        if (typeof AdditionalFields === "undefined") {
            return "";
        }

        const values = (row.extended_attributes || []).filter(
            attr =>
                attr.record_id == row.booking_id &&
                attr.value != null &&
                attr.value !== ""
        );
        if (!values.length) {
            return "";
        }

        return AdditionalFields.renderExtendedAttributesValues(
            values,
            fieldTypes,
            authorisedValues,
            row.booking_id
        ).join("<br>");
    }

    return {
        statusBadge,
        itemContent,
        actionsContent,
        additionalFieldsContent,
        highlightRow,
    };
})();
