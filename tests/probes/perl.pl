use strict;
use warnings;
use lib 'bindings/perl';
use JSON::XS qw(decode_json);

sub total {
    my $ops=$_[0]->{InitialExecutionState}{Operations};
    my $n=scalar @$ops;
    for (@$ops){ $n+=length($_->{StepDetails}{Result}) if $_->{StepDetails} }
    return $n;
}
if ($ENV{BENCH_UPSTREAM}) {
    require AWS::Lambda::Bootstrap;
    my $c=AWS::Lambda::Bootstrap->new(handler=>'demo.handler');
    for (1..$ARGV[1]){
        my ($d,$ctx)=$c->lambda_next();
        $c->lambda_response(total($d),$ctx);
    }
    exit;
}
require UniversalRIC;
my $c=UniversalRIC->new($ENV{AWS_LAMBDA_RUNTIME_API});
if(my $test=$ENV{SNAP_TEST}){
    $c->snapstart(sub { print "before\n"; die "before" if $test eq "before" },
                  sub { die unless length($_[0])==32;
                        print "after ",unpack("H16",$_[0]),"\n";
                        die "after" if $test eq "after" });
    print "ready\n";
} elsif (@ARGV && $ARGV[0] eq "binary") {
    for (1..$ARGV[1]) {
        my $e=$c->poll();
        if (!$ARGV[2]) { $c->post($e,$e->{body},$e->{type}); }
        else {
            my $s=$c->stream($e,$e->{type});
            $s->write($e->{body}) for 1..$ARGV[2];
            $s->finish();
        }
    }
} elsif (@ARGV){
    for (1..$ARGV[1]){
        my $e=$c->poll();
        $c->post($e,"".total(decode_json($e->{body})));
    }
} else {
    $c->lifecycle(0,"Init","{}");
    $c->restore();
    $c->lifecycle(1,"Restore","{}");
    for my $i (1..4){
        my $e=$c->poll();
        die unless join(",",@$e{qw(tenant trace arn context identity deadline)})
            eq "tenant,trace-123,arn:example,context,identity,1900000000000";
        if ($i==1){ $c->post($e,$e->{body},$e->{type}); }
        elsif ($i==2){$c->post($e,"{}",undef,"Handler","trace");}
        else {
            my $s=$c->stream($e,$e->{type});
            $s->write("first");
            die unless getc(STDIN) eq "y";
            if($i==3){
                $s->write("");
                $s->write($e->{body}) for 1..4;
                $s->finish();
            } else { $s->finish("Midstream","{}") }
        }
    }
}
