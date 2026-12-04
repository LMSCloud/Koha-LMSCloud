[% USE raw %]
[% USE Koha %]
[% USE Asset %]
[% USE To %]
[% USE AdditionalFields %]
[% USE ItemTypes %]

[% SET booking_additional_fields = AdditionalFields.with_authorised_values({ tablename => 'bookings' }) %]
[%# LMSCloud: all item types with their parent type, so the modal can offer a parent item type for its child types %]
[%~
    SET booking_item_types = {};
    FOREACH itemtype IN ItemTypes.Get();
        booking_item_types.${itemtype.itemtype} = { description => itemtype.translated_description, parent_type => itemtype.parent_type };
    END
~%]
[%# LMSCloud: a quieter calendar look, see the stylesheet %]
[% Asset.css("css/lmscloud-booking-calendar.css") | $raw %]
[% PROCESS 'i18n.inc' %]
<style nonce="[% Koha.CSPNonce | $raw %]">
    body {
        --lms-booking-details-idle: "[% t('Point at a day to see its bookings') | html %]";
    }
</style>
<div id="booking-modal-mount">
    [%# Same fallback as the OPAC island and the due date calculation in Koha/REST/V1/CirculationRules.pm %]
    <booking-modal
        biblionumber="[% biblionumber | html %]"
        show-patron-select
        show-item-details-selects
        show-pickup-location-select
        date-range-constraint="[% (Koha.Preference('BookingDateRangeConstraint') || 'issuelength_with_renewals') | html %]"
    ></booking-modal>
</div>
[% Asset.js("js/modals/booking.js") | $raw %]
<script nonce="[% Koha.CSPNonce | $raw %]" type="module">
    // Field definitions and their authorised values are template data, so they
    // are attached once rather than carried on every trigger
    const island = document.querySelector("booking-modal");
    if (island) {
        island.extendedAttributeTypes = [% To.json(booking_additional_fields.fields) | $raw %];
        island.authorizedValues = [% To.json(booking_additional_fields.authorised_values_by_category) | $raw %];
        island.itemTypeHierarchy = [% To.json(booking_item_types) | $raw %];
        island.showAdditionalFields = true;
    }
</script>
