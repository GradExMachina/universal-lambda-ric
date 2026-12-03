sub handler {
    my ($event, $context) = @_;
    die "fixture failure" if $event->{value} eq "fail";
    if ($event->{value} eq "stream") {
        return sub {
            my $writer = $_[0]->("application/octet-stream");
            $writer->write("a" x 65536) for 1..128;
            $writer->close;
        };
    }
    return {id => $context->aws_request_id, n => length $event->{value}};
}

my $paused;
sub before_snapshot { $paused = 1 }
sub after_restore { die "invalid restore" unless $paused && length($_[0]) == 32 }
1;
