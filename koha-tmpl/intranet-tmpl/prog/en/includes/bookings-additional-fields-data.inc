[% USE raw %]
[% USE To %]
[% USE AdditionalFields %]
[%# LMSCloud: the booking additional field definitions for the bookings tables as template data %]
[%# The API for them needs manage_additional_fields, so staff without it saw field ids instead of names %]
[%# js/tables/bookings.js and js/bookings/tables/columns.js use this before falling back to the API %]
[% SET booking_additional_fields_data = AdditionalFields.with_authorised_values({ tablename => 'bookings' }) %]
<script nonce="[% Koha.CSPNonce | $raw %]">
    (() => {
        const fields = [% To.json(booking_additional_fields_data.fields) | $raw %];
        const valuesByCategory = [% To.json(booking_additional_fields_data.authorised_values_by_category) | $raw %];
        const fieldTypes = {};
        fields.forEach(field => {
            fieldTypes[field.extended_attribute_type_id] = {
                name: field.name,
                authorised_value_category_name: field.authorised_value_category_name,
            };
        });
        const authorisedValues = {};
        Object.entries(valuesByCategory).forEach(([category, values]) => {
            authorisedValues[category] = {};
            values.forEach(value => {
                authorisedValues[category][value.value] = value.description;
            });
        });
        window.bookingAdditionalFieldsData = { fieldTypes, authorisedValues };
    })();
</script>
