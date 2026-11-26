/* global __ $biblio_to_html $date escape_str AdditionalFields AdditionalFilters BookingsTable patron_borrowernumber table_settings_bookings_table */

// Bookings
var bookings_table;
$(document).ready(function () {
    if (!$("#bookings_table").length) {
        return;
    }

    let additional_fields_loading;

    const af = AdditionalFilters.init([
        "filter-completed",
        "filter-cancelled",
    ]).onChange(() => {
        if (bookings_table) {
            bookings_table.DataTable().ajax.reload();
        }
    });

    const additional_filters = {
        patron_id: patron_borrowernumber,
        ...af.build({
            status: ({ filters, isNotApplied }) => {
                const defaults = ["new", "issued"];
                const filtered = [...defaults];
                if (isNotApplied(filters["filter-cancelled"])) {
                    filtered.push("cancelled");
                }
                if (isNotApplied(filters["filter-completed"])) {
                    filtered.push("completed");
                }
                return { "-in": filtered };
            },
        }),
    };

    // Load bookings table on page load
    if (window.location.hash === "#bookings_panel") {
        loadBookingsTable();
    }
    // Load bookings table on tab selection
    $("#bookings-tab").on("click", function () {
        loadBookingsTable();
    });

    /**
     * Load the booking additional field definitions and the descriptions of
     * the authorised values they use, once per page
     *
     * @returns {Promise<{fieldTypes: Object, authorisedValues: Object}>}
     */
    function loadAdditionalFields() {
        // Template data, see bookings-additional-fields-data.inc: the API
        // below needs manage_additional_fields
        if (window.bookingAdditionalFieldsData) {
            additional_fields_loading ??= Promise.resolve(
                window.bookingAdditionalFieldsData
            );
            return additional_fields_loading;
        }
        if (typeof AdditionalFields === "undefined") {
            additional_fields_loading ??= Promise.resolve({
                fieldTypes: {},
                authorisedValues: {},
            });
            return additional_fields_loading;
        }
        additional_fields_loading ??=
            AdditionalFields.fetchAndProcessExtendedAttributes("booking")
                .then(fieldTypes => {
                    const categories = Object.values(fieldTypes)
                        .map(field => field.authorised_value_category_name)
                        .filter(Boolean);
                    return AdditionalFields.fetchAndProcessAuthorizedValues(
                        categories
                    ).then(authorisedValues => ({
                        fieldTypes,
                        authorisedValues,
                    }));
                })
                .catch(() => ({ fieldTypes: {}, authorisedValues: {} }));
        return additional_fields_loading;
    }

    function loadBookingsTable() {
        if (bookings_table || additional_fields_loading) {
            return;
        }
        loadAdditionalFields().then(({ fieldTypes, authorisedValues }) => {
            var bookings_table_url = "/api/v1/bookings";
            bookings_table = $("#bookings_table").kohaTable(
                {
                    ajax: {
                        url: bookings_table_url,
                    },
                    embed: [
                        "biblio",
                        "item",
                        "item.checkout",
                        "patron",
                        "extended_attributes",
                    ],
                    createdRow: function (row, data) {
                        BookingsTable.highlightRow(data, row);
                    },
                    columns: [
                        {
                            data: "booking_id",
                            title: __("Booking ID"),
                        },
                        {
                            data: "",
                            title: __("Status"),
                            name: "status",
                            searchable: false,
                            orderable: false,
                            render: function (data, type, row, meta) {
                                return BookingsTable.statusBadge(row);
                            },
                        },
                        {
                            data: "biblio.title",
                            title: __("Title"),
                            searchable: true,
                            orderable: true,
                            render: function (data, type, row, meta) {
                                return $biblio_to_html(row.biblio, {
                                    link: "bookings",
                                });
                            },
                        },
                        {
                            data: "item.external_id",
                            title: __("Item"),
                            searchable: true,
                            orderable: true,
                            defaultContent: __("Any item"),
                            render: function (data, type, row, meta) {
                                return BookingsTable.itemContent(row);
                            },
                        },
                        {
                            data: "item.callnumber",
                            title: __("Call number"),
                            searchable: true,
                            orderable: true,
                            render: function (data, type, row, meta) {
                                return escape_str(row.item?.callnumber ?? "");
                            },
                        },
                        {
                            data: "start_date",
                            title: __("Start date"),
                            searchable: true,
                            orderable: true,
                            render: function (data, type, row, meta) {
                                return $date(row.start_date);
                            },
                        },
                        {
                            data: "end_date",
                            title: __("End date"),
                            searchable: true,
                            orderable: true,
                            render: function (data, type, row, meta) {
                                return $date(row.end_date);
                            },
                        },
                        {
                            data: "extended_attributes",
                            title: __("Additional fields"),
                            searchable: false,
                            orderable: false,
                            render: function (data, type, row, meta) {
                                return BookingsTable.additionalFieldsContent(
                                    row,
                                    fieldTypes,
                                    authorisedValues
                                );
                            },
                        },
                        {
                            data: "",
                            title: __("Actions"),
                            class: "actions",
                            searchable: false,
                            orderable: false,
                            render: function (data, type, row, meta) {
                                return BookingsTable.actionsContent(row);
                            },
                        },
                    ],
                },
                table_settings_bookings_table,
                0,
                additional_filters
            );
        });
    }
});
