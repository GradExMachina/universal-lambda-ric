package UniversalBootstrap;
use strict;
use warnings;
use UniversalRIC;
use JSON::XS qw(encode_json decode_json);
use parent 'AWS::Lambda::Bootstrap';

sub lambda_next {
    my $self = shift;
    delete $self->{event};
    my $e = $self->{event} = $self->{ric}->poll;
    return decode_json($e->{body}), AWS::Lambda::Context->new(
        deadline_ms => $e->{deadline}, aws_request_id => $e->{id},
        invoked_function_arn => $e->{arn}, trace_id => $e->{trace}, tenant_id => $e->{tenant});
}

sub error_json { encode_json({errorMessage => "$_[0]", errorType => ref($_[0]) || "Error"}) }

sub lambda_init_error {
    my ($self, $error) = @_;
    $self->{ric}->lifecycle(0, "Perl.InitError", error_json($error));
}
sub lambda_error {
    my ($self, $error) = @_;
    $self->{ric}->post($self->{event}, error_json($error), "application/json", "Perl.Error");
}
sub lambda_response {
    my ($self, $result) = @_;
    my $body = eval { encode_json($result) };
    return $self->lambda_error($@) if $@;
    $self->{ric}->post($self->{event}, $body);
}
sub lambda_response_streaming {
    my ($self, $producer) = @_;
    my $writer;
    eval {
        $producer->(sub {
            die "duplicate writer" if $writer;
            my $s = $self->{ric}->stream($self->{event}, shift // "application/octet-stream");
            $writer = bless {stream => $s}, 'RicWriter';
        });
        die "missing writer" unless $writer;
        1;
    } or do {
        my $error = $@;
        return $self->lambda_error($error) unless $writer;
        die $error unless $writer->{stream};
        return $writer->{stream}->finish("Perl.Error", error_json($error));
    };
    $writer->close;
}
sub RicWriter::write { $_[0]->{stream}->write($_[1]) }
sub RicWriter::close {
    my $stream = delete $_[0]->{stream};
    $stream->finish if $stream;
}

my $boot = UniversalBootstrap->new(handler => shift, task_root => $ENV{LAMBDA_TASK_ROOT} // "/var/task");
$boot->{ric} = UniversalRIC->new($boot->{runtime_api});
$boot->_init or exit 1;
$boot->{ric}->snapstart(\&main::before_snapshot, \&main::after_restore)
    if defined &main::before_snapshot || defined &main::after_restore;
$boot->handle_events;
