package UniversalRIC;
use strict;
use warnings;
use FFI::Platypus 2.00;
use FFI::Platypus::Buffer qw(buffer_to_scalar scalar_to_buffer);
use File::Basename qw(dirname);

my $ffi=FFI::Platypus->new(api=>2);
$ffi->lib(dirname(__FILE__)."/../../dist/libfadews_ric_ffi.so");
$ffi->attach(ric_init=>['string','string']=>'opaque');
$ffi->attach(ric_free=>['opaque']=>'void');
$ffi->attach(ric_acquire=>['opaque']=>'opaque');
$ffi->attach(ric_release=>['opaque','opaque','uint8']=>'void');
$ffi->attach(ric_poll=>['opaque']=>'int');
$ffi->attach(ric_view=>['opaque','int','size_t*']=>'opaque');
$ffi->attach(ric_post=>[qw(opaque string opaque size_t string string string string)]=>'int');
$ffi->attach(ric_restore_next=>['opaque']=>'int');
$ffi->attach(ric_lifecycle_error=>[qw(opaque uint8 string opaque size_t)]=>'int');
$ffi->attach(ric_stream_open=>[qw(opaque string string string opaque*)]=>'int');
$ffi->attach(ric_stream_write=>[qw(opaque opaque size_t)]=>'int');
$ffi->attach(ric_stream_finish=>[qw(opaque string opaque size_t)]=>'int');
$ffi->attach(ric_stream_abort=>['opaque']=>'void');

sub check { die "Runtime API error $_[0]" if $_[0] != 0 }
sub text {
    for (@_) { die "NUL in text" if defined && index($_,"\0")>=0 }
}
sub new {
    my ($class,$addr)=@_;
    text($addr);
    my $pool=ric_init($addr,'perl') or die "invalid endpoint";
    my $p=ric_acquire($pool);
    ric_free($pool);
    return bless \$p,$class;
}
sub CLONE_SKIP {1}
sub DESTROY { ric_release(undef,${$_[0]},0) }
sub poll {
    my ($s)=@_;
    check(ric_poll($$s));
    my %e;
    my $i=-1;
    for my $field (qw(body deadline id trace arn context identity tenant type inv)){
        my $n=0;
        my $p=ric_view($$s,$i++,\$n);
        $e{$field}=$n ? buffer_to_scalar($p,$n) : "";
    }
    return \%e;
}
sub post {
    my ($s,$e,$b,$type,$kind,$trace)=@_;
    $type//="application/json";
    $trace//="" if defined $kind;
    text($e->{id},$e->{inv},$type,$kind,$trace);
    check(ric_post($$s,$e->{id},scalar_to_buffer($b),$type,$e->{inv},$trace,$kind));
}
sub lifecycle {
    my ($s,$restore,$kind,$body)=@_;
    text($kind);
    check(ric_lifecycle_error($$s,$restore?1:0,$kind,scalar_to_buffer($body)));
}
sub restore { check(ric_restore_next(${$_[0]})) }
sub snapstart {
    my ($s,$before,$after)=@_;
    return unless ($ENV{AWS_LAMBDA_INITIALIZATION_TYPE}//"") eq "snap-start";
    eval { $before->(); 1 } or do {
        my $e=$@;
        $s->lifecycle(0,"Runtime.BeforeSnapshotError",'{"errorMessage":"Before snapshot failed"}');
        die $e;
    };
    $s->restore();
    eval {
        open(my $f,'<:raw','/dev/urandom') or die $!;
        read($f,my $seed,32)==32 or die "entropy read";
        close $f;
        $after->($seed); 1
    } or do {
        my $e=$@;
        $s->lifecycle(1,"Runtime.AfterRestoreError",'{"errorMessage":"After restore failed"}');
        die $e;
    };
}
sub stream {
    my ($s,$e,$type)=@_;
    text($e->{id},$e->{inv},$type);
    my $p;
    check(ric_stream_open($$s,$e->{id},$type,$e->{inv},\$p));
    return bless \$p,'UniversalRIC::Stream';
}

package UniversalRIC::Stream;
sub CLONE_SKIP {1}
sub abort {
    my ($s)=@_;
    UniversalRIC::ric_stream_abort($$s) if $$s;
    $$s=undef;
}
sub DESTROY { $_[0]->abort }
sub write {
    my ($s,$b)=@_;
    die "closed" unless $$s;
    UniversalRIC::check(UniversalRIC::ric_stream_write($$s,UniversalRIC::scalar_to_buffer($b)));
}
sub finish {
    my ($s,$kind,$b)=@_;
    $b//="";
    UniversalRIC::text($kind);
    my $p=$$s or die "closed";
    $$s=undef;
    UniversalRIC::check(UniversalRIC::ric_stream_finish($p,$kind,UniversalRIC::scalar_to_buffer($b)));
}
1;
