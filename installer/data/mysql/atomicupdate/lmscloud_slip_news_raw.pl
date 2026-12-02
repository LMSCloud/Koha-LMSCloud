use Modern::Perl;
use Koha::Installer::Output qw(say_info say_success);

return {
    bug_number  => "",
    description => "Print the news in notices as HTML again after the conversion of 23.06.00.041",
    up          => sub {
        my ($args) = @_;
        my ( $dbh, $out ) = @$args{qw(dbh out)};

        # 23.06.00.041 turned <<additional_contents.content>> into an HTML-escaped
        # TT variable, so news written in the editor prints its markup as text.
        # The news body is HTML by design and is shown unescaped on the OPAC and
        # staff home pages; new installations get the unescaped variable too.
        my $updated = $dbh->do(
            q{
                UPDATE letter
                SET content = REPLACE(content, '[% content.content | html %]', '[% content.content %]')
                WHERE content LIKE '%[\% content.content | html \%]%'
            }
        );
        if ( $updated > 0 ) {
            say_success( $out, sprintf "Printed the news as HTML in %d notice(s)", $updated );
        } else {
            say_info( $out, "No notice prints escaped news" );
        }
    },
};
