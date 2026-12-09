#
# An object to handle checkout status
#

package C4::SIP::ILS::Transaction::Checkout;

use warnings;
use strict;

use POSIX        qw(strftime);
use C4::SIP::Sip qw( siplog );
use Data::Dumper;
use CGI qw ( -utf8 );

use C4::SIP::ILS::Transaction;

use C4::Context;
use C4::Circulation qw( AddIssue GetIssuingCharges CanBookBeIssued ProcessOfflineIssue );
use C4::Members;
use Koha::DateUtils qw( dt_from_string );
use Koha::Items;

use parent qw(C4::SIP::ILS::Transaction);

# Most fields are handled by the Transaction superclass
my %fields = (
    security_inhibit => 0,
    due              => undef,
    renew_ok         => 0,
);

sub new {
    my $class = shift;
    my $self  = $class->SUPER::new();
    foreach my $element ( keys %fields ) {
        $self->{_permitted}->{$element} = $fields{$element};
    }
    @{$self}{ keys %fields } = values %fields;
    return bless $self, $class;
}

sub do_checkout {
    my $self              = shift;
    my $account           = shift;
    my $no_block_due_date = shift;
    siplog( 'LOG_DEBUG', "ILS::Transaction::Checkout performing checkout..." );
    my $shelf   = $self->{item}->hold_attached;
    my $barcode = $self->{item}->id;
    my $patron  = Koha::Patrons->find( $self->{patron}->{borrowernumber} );
    my $overridden_duedate;    # usually passed as undef to AddIssue
    my $prevcheckout_block_checkout         = $account->{prevcheckout_block_checkout};
    my $allow_additional_materials_checkout = $account->{allow_additional_materials_checkout};
    my ( $issuingimpossible, $needsconfirmation, $messages ) = _can_we_issue( $patron, $barcode, 0 );

    if ($no_block_due_date) {
        my $year   = substr( $no_block_due_date, 0,  4 );
        my $month  = substr( $no_block_due_date, 4,  2 );
        my $day    = substr( $no_block_due_date, 6,  2 );
        my $hour   = substr( $no_block_due_date, 12, 2 );
        my $minute = substr( $no_block_due_date, 14, 2 );
        my $second = substr( $no_block_due_date, 16, 2 );

        my $iso = "$year-$month-$day $hour:$minute:$second";
        $no_block_due_date = dt_from_string( $iso, "iso" );
    }

    my $noerror     = 1;    # If set to zero we block the issue
    my $chargeerror = 0;
    if ( keys %{$issuingimpossible} ) {
        foreach ( keys %{$issuingimpossible} ) {

            # do something here so we pass these errors
            $self->screen_msg("Issue failed : $_");
            $noerror = 0;
            last;
        }
    } elsif ( scalar keys %$needsconfirmation ) {

        # PREVISSUE is a lower ranked reason to prevent a checkout
        # We make sure, PREVISSUE ist processed as last needsconfirmation
        # condition which might prevent a checkout: rename PREVISSUE to XXPREVISSUE
        if ( exists( $needsconfirmation->{PREVISSUE} ) ) {
            $needsconfirmation->{XXPREVISSUE} = delete $needsconfirmation->{PREVISSUE};
        }
        foreach my $confirmation ( sort keys %{$needsconfirmation} ) {
            if ( $confirmation eq 'RENEW_ISSUE' ) {
                $self->screen_msg("Item already checked out to you: renewing item.");
            } elsif ( $confirmation eq 'RESERVED' and !C4::Context->preference("AllowItemsOnHoldCheckoutSIP") ) {
                $self->screen_msg("Item is reserved for another patron upon return.");
                $noerror = 0;
                last;
            } elsif ( $confirmation eq 'RESERVED' and C4::Context->preference("AllowItemsOnHoldCheckoutSIP") ) {
                next;
            } elsif ( $confirmation eq 'RESERVE_WAITING'
                or $confirmation eq 'TRANSFERRED'
                or $confirmation eq 'PROCESSING' )
            {
                $self->screen_msg("Item is on hold for another patron.");
                $noerror = 0;
                last;
            } elsif ( $confirmation eq 'ISSUED_TO_ANOTHER' and C4::Context->preference("AllowItemsOnLoanCheckoutSIP") )
            {
                next;
            } elsif ( $confirmation eq 'ISSUED_TO_ANOTHER' and !C4::Context->preference("AllowItemsOnLoanCheckoutSIP") )
            {
                $self->screen_msg("Item already checked out to another patron.  Please return item for check-in.");
                $noerror = 0;
                last;
            } elsif ( $confirmation eq 'DEBT' ) {
                $self->screen_msg('Outstanding Fines block issue');
                $noerror = 0;
                last;
            } elsif ( $confirmation eq 'HIGHHOLDS' ) {
                $overridden_duedate = $needsconfirmation->{$confirmation}->{returndate};
                $self->screen_msg('Loan period reduced for high-demand item');
            } elsif ( $confirmation eq 'RENTALCHARGE' ) {
                if ( $self->{fee_ack} ne 'Y' ) {
                    $chargeerror = 1;
                }
            } elsif ( $confirmation eq 'CURRENTISSUE' ) {
                $self->screen_msg("This item is currently checked out to you.");
                $noerror = 0 if ($prevcheckout_block_checkout);
                last         if ($prevcheckout_block_checkout);
            } elsif ( $confirmation eq 'XXPREVISSUE' ) {
                $self->screen_msg("This item was previously checked out by you");
                $noerror = 0 if ($prevcheckout_block_checkout);
                last         if ($prevcheckout_block_checkout);
            } elsif ( $confirmation eq 'ADDITIONAL_MATERIALS' ) {
                if ($allow_additional_materials_checkout) {
                    my $item = Koha::Items->find( { barcode => $barcode } );
                    $self->screen_msg( 'Item has additional materials: ' . $item->materials );
                } else {
                    $self->screen_msg('Item must be checked out at a circulation desk');
                    $noerror = 0;
                    last;
                }
            } elsif ( $confirmation eq 'RECALLED' ) {
                $self->screen_msg('Item has been recalled for another patron');
                $noerror = 0;
                last;
            } else {

                # We've been returned a case other than those above
                $self->screen_msg("Item cannot be issued: $confirmation");
                $noerror = 0;
                siplog( 'LOG_DEBUG', "Blocking checkout Reason:$confirmation" );
                last;
            }
        }
    }
    my $itemnumber = $self->{item}->{itemnumber};
    my ( $fee, undef ) = GetIssuingCharges( $itemnumber, $patron->borrowernumber );
    if ( $fee > 0 ) {
        $self->{sip_fee_type} = '06';
        $self->{fee_amount}   = sprintf '%.2f', $fee;
        if ( $self->{fee_ack} eq 'N' ) {
            $noerror = 0;

            # Display a confirmation about issuing charges only if there are no other errors blocking the checkout
            # E.g. a patrons confirms a charge and cannot borrow the book later due to an age restriction
            $self->screen_msg("Please confirm issuing charges!");
        }
    }

    # Just in case $chargerror was set as $needsconfirmation result and $noerror is still not set
    # which actually should never happen because GetIssuingCharges should return a fee > 0
    if ( $noerror && $chargeerror ) {
        $noerror = 0;
        $self->screen_msg("Unconfirmed rental charges block checkout!");
    }

    if ( $noerror == 0 && !$no_block_due_date ) {
        $self->ok(0);
        return $self;
    }

    if ($no_block_due_date) {

        # A due date the device sends too early is ignored, so the due date is
        # calculated from the circulation rules (some devices send the transaction time)
        undef $no_block_due_date unless _no_block_due_date_is_usable($no_block_due_date);
        $overridden_duedate = $no_block_due_date;
        my ( $msg, $checkout ) = ProcessOfflineIssue(
            {
                cardnumber => $patron->cardnumber,
                barcode    => $barcode,
                due_date   => $no_block_due_date,
                timestamp  => dt_from_string,
            }
        );
        $self->{due} = $self->duedatefromissue( $checkout, $itemnumber );
    } else {

        # can issue
        my $recall_id;
        foreach ( keys %{$messages} ) {
            if ( $_ eq "RECALLED" ) {
                $recall_id = $messages->{RECALLED};
            }
        }
        my $issue = AddIssue(
            $patron, $barcode,
            $overridden_duedate,
            0, undef, undef,
            {
                recall_id     => $recall_id,
                confirmations => [ grep { /^[A-Z_]+$/ } keys %{$needsconfirmation} ],
                forced        => [ keys %{$issuingimpossible} ]
            }
        );
        $self->{due} = $self->duedatefromissue( $issue, $itemnumber );
    }

    $self->ok(1);
    return $self;
}

# The due date of a no-block checkout is used only if it lies at least the margin
# sip_no_block_due_date_margin (koha-conf.xml) after now: a number with the unit
# m (minutes), h (hours) or d (days, also without a unit); default 1d, so a device
# clock that is hours off cannot pass it around midnight. With 0 or less, any due
# date in the future is used. A past due date is never used.
my %margin_unit_minutes = ( m => 1, h => 60, d => 24 * 60 );

sub _no_block_due_date_is_usable {
    my ($due_date) = @_;

    my $now = dt_from_string;
    return 0 if DateTime->compare( $due_date, $now ) <= 0;

    my $margin = C4::Context->config('sip_no_block_due_date_margin') // '';
    my ( $amount, $unit ) = $margin =~ /^\s*(-?\d+)\s*([mhd]?)\s*$/i ? ( $1, lc $2 ) : ( 1, 'd' );
    return 1 if $amount <= 0;

    my $earliest = $now->clone->add( minutes => $amount * $margin_unit_minutes{ $unit || 'd' } );
    return DateTime->compare( $due_date, $earliest ) >= 0 ? 1 : 0;
}

sub _can_we_issue {
    my ( $patron, $barcode, $pref ) = @_;

    my ( $issuingimpossible, $needsconfirmation, $alerts, $messages ) =
        CanBookBeIssued( $patron, $barcode, undef, 0, $pref );
    for my $href ( $issuingimpossible, $needsconfirmation ) {

        # some data is returned using lc keys we only
        foreach my $key ( keys %{$href} ) {
            if ( $key =~ m/[^A-Z_]/ ) {
                delete $href->{$key};
            }
        }
    }
    return ( $issuingimpossible, $needsconfirmation, $messages );
}

1;
__END__
