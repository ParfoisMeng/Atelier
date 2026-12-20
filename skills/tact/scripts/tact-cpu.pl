# Launched by tact.sh for non-interactive commands. No CPAN packages.
use strict;
use warnings;
use POSIX qw(setpgid WNOHANG);
use Fcntl qw(LOCK_EX LOCK_NB);
use Time::HiRes qw(sleep clock_gettime CLOCK_MONOTONIC);
use List::Util qw(min max sum);

my ($trace, $pool) = splice @ARGV, 0, 2;
sub now { clock_gettime(CLOCK_MONOTONIC) }
sub plain {
    warn "cpu=nice\n" if $trace;
    exec { $ARGV[0] } @ARGV or die "Tact: $ARGV[0]: $!\n";
}

my $mac = $^O eq 'darwin';
my $cores = $mac ? qx(/usr/sbin/sysctl -n hw.logicalcpu) : qx(getconf _NPROCESSORS_ONLN);
my $hz = $mac ? 1 : POSIX::sysconf(&POSIX::_SC_CLK_TCK);
plain() unless $cores && $cores > 0 && $hz && -w $pool;

# Keep cumulative CPU times per PID so completed processes never subtract work.
sub snapshot {
    my %ticks;
    my $busy;
    if ($mac) {
        open my $ps, '-|', '/bin/ps', '-A', '-o', 'pid=,pgid=,time=' or return;
        while (<$ps>) {
            next unless /^\s*(\d+)\s+(\d+)\s+(?:(\d+):)?(\d+):([\d.]+)/;
            $ticks{$1} = [$2, ($3 || 0)*3600 + $4*60 + $5];
        }
        close $ps or return;
    } else {
        open my $stat, '<', '/proc/stat' or return;
        my @cpu = split ' ', scalar <$stat>;
        $busy = sum(@cpu[1,2,3,6,7,8]) / $hz;
        for my $name (glob '/proc/[0-9]*/stat') {
            open my $file, '<', $name or next;
            my $line = <$file> // next;
            next unless $line =~ s/^(\d+) \(.*\) //;
            my $pid = $1;
            my @v = split ' ', $line;
            $ticks{$pid} = [$v[2], ($v[11] + $v[12]) / $hz];
        }
    }
    return unless %ticks;
    return [now(), $busy, \%ticks];
}

my $previous = snapshot() or plain();
my $worker = fork();
defined $worker or plain();
if (!$worker) {
    setpgid(0, 0) or die "Tact: setpgid: $!\n";
    $ENV{TACT_CPU_OWNER} = $$;
    exec { $ARGV[0] } @ARGV or die "Tact: $ARGV[0]: $!\n";
}
setpgid($worker, $worker);
my $slot = "$pool/cpu.$worker";
open my $seat, '>', $slot or die "Tact: $slot: $!\n";
flock($seat, LOCK_EX) or die "Tact: $slot: $!\n";

# List only active groups in this Codex home. A crash releases the seat lock.
sub members {
    my %active = ($worker => 1);
    opendir my $dir, $pool or return %active;
    while (my $name = readdir $dir) {
        next unless $name =~ /^cpu\.(\d+)$/ && $1 != $worker;
        my $group = $1;
        open my $f, '<', "$pool/$name" or next;
        if (flock($f, LOCK_EX | LOCK_NB)) { unlink "$pool/$name" }
        else { $active{$group} = 1 }
    }
    return %active;
}

# Share spare CPU after allowing for the measured demand of quieter groups.
sub adjust {
    my ($current, $duty) = @_;
    my $scale = $cores * ($current->[0] - $previous->[0]);
    my %active = members();
    my ($managed, $total) = (0, 0);
    my %usage;
    while (my ($pid, $entry) = each %{$current->[2]}) {
        my ($group, $time) = @$entry;
        my $old = $previous->[2]{$pid};
        my $used = max(0, $time - ($old ? $old->[1] : 0)) / $scale;
        $total += $used;
        $managed += $used if $active{$group};
        $usage{$group} += $used if $active{$group};
    }
    $total = ($current->[1] - $previous->[1]) / $scale unless $mac;
    $previous = $current;
    my $budget = max(0.10, 0.85 - max(0, $total - $managed));
    my $count = scalar keys %active;
    my $mine = $usage{$worker} || 0;
    my ($left, $remaining) = ($budget, $count);
    my @peers = map { ($usage{$_} || 0) * 1.25 + 0.005 }
                grep { $_ != $worker } keys %active;
    for my $demand (sort { $a <=> $b } @peers) {
        last if $demand >= $left / $remaining;
        $left -= $demand;
        --$remaining;
    }
    my $cap = $left / $remaining;
    my $next = $mine > 0 ? min(1, max(0.05, $duty * $cap / $mine)) : 1;
    printf STDERR "tasks=%d pool=%.1f%% cap=%.1f%% task=%.1f%% duty=%.1f%%\n",
        $count, 100*$budget, 100*$cap, 100*$mine, 100*$next if $trace;
    return $next;
}

# A separate reader resumes a paused group if the controller is killed.
my ($guard, $pipe);
sub start_guard {
    pipe(my $read, $pipe) or return;
    $guard = fork();
    return unless defined $guard;
    if (!$guard) {
        close $pipe;
        close $seat;
        $SIG{$_} = 'IGNORE' for qw(INT TERM HUP);
        my $byte;
        kill 'CONT', -$worker unless sysread($read, $byte, 1);
        POSIX::_exit(0);
    }
    close $read;
    return 1;
}

my $ending;
for my $sig (qw(INT TERM HUP)) {
    $SIG{$sig} = sub {
        $ending = 1;
        kill $sig, -$worker;
        kill 'CONT', -$worker;
    };
}
# Both STOP and CONT can interrupt sleep with SIGCHLD on Linux.
sub pace {
    my $until = now() + shift;
    while (!$ending && (my $left = $until - now()) > 0) { sleep($left) }
}
$SIG{CHLD} = sub {};
my $duty = 1;
warn "cpu=adaptive group=$worker\n" if $trace;
while (waitpid($worker, WNOHANG) == 0) {
    if (!$ending && now() - $previous->[0] >= 2) {
        my $sample = snapshot();
        if ($sample) { $duty = adjust($sample, $duty) }
        else { $ending = 1; $duty = 1; warn "cpu=nice\n" if $trace }
    }
    if (!$ending && $duty < 0.99 && ($guard || start_guard())) {
        kill 'STOP', -$worker;
        pace(0.20 * (1 - $duty));
        kill 'CONT', -$worker;
        pace(0.20 * $duty);
    } else {
        sleep(0.2);
    }
}
my $status = $?;
unlink $slot;
if ($guard) {
    local $SIG{PIPE} = 'IGNORE';
    syswrite($pipe, 'x');
    waitpid($guard, 0);
}
exit(($status & 127) ? 128 + ($status & 127) : $status >> 8);
