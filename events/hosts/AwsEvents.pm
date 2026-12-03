package AwsEvents;
use strict;
use warnings;
use FFI::Platypus 2.00;
use FFI::Platypus::Buffer qw(scalar_to_buffer);
use File::Basename qw(dirname);

my $ffi = FFI::Platypus->new(api => 2);
$ffi->lib(dirname(__FILE__) . "/../../dist/events/libuniversal_ric_events.so");
$ffi->attach(ric_event_check => ['opaque', 'size_t', 'opaque', 'size_t'] => 'sint32');

sub check {
    my ($model, $payload) = @_;
    return ric_event_check(scalar_to_buffer($model), scalar_to_buffer($payload));
}
1;
