[% USE raw %]
<!-- slip-print.inc -->
[% INCLUDE 'print-window-root.inc' %]
<script>
    [% IF ( Koha.Preference('IntranetSlipPrinterJS') ) %]
        let autoprint = false;
        [% Koha.Preference('IntranetSlipPrinterJS') | $raw %]
    [% ELSE %]
        let autoprint = true;
        window.addEventListener('load', function() {
            // Browsers postpone a print() called while the page is still loading,
            // which includes the load event, and return at once. Called after it,
            // print() returns once the print dialog is closed
            setTimeout(function () {
                const started = Date.now();
                window.print();
                // Silent printing (Firefox print.always_print_silent) returns
                // at once and prints in the background; closing a popup window
                // at once cancels that print, so wait as 22.11 did
                const delay = Date.now() - started < 500 ? 1000 : 0;
                setTimeout(function () {
                    window.close();
                }, delay);
            });
        });
    [% END %]
</script>
<!-- / slip-print.inc -->
