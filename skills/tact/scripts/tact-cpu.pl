# Launched by tact.sh for non-interactive commands. No CPAN packages.
use strict;
use warnings;
use POSIX qw(setpgid WNOHANG);
use Fcntl qw(LOCK_EX LOCK_NB);
use Time::HiRes qw(sleep clock_gettime CLOCK_MONOTONIC);
use List::Util qw(min max sum);

my ($trace, $pool, $reserve_io, $reserve_gpu) = splice @ARGV, 0, 4;
sub now { clock_gettime(CLOCK_MONOTONIC) }
sub plain {
    warn "cpu=nice\n" if $trace;
    exec { $ARGV[0] } @ARGV or die "Tact: $ARGV[0]: $!\n";
}

my $mac = $^O eq 'darwin';
my $cores = $mac ? qx(/usr/sbin/sysctl -n hw.logicalcpu) : qx(getconf _NPROCESSORS_ONLN);
my $hz = $mac ? 1 : POSIX::sysconf(&POSIX::_SC_CLK_TCK);
plain() unless $cores && $cores > 0 && $hz && -w $pool;

my $worker;

# Read only this group's device counters. Shared DRM fds refer to one client.
sub linux_devices {
    my ($pid, $entry, $engines) = @_;
    if (open my $io, '<', "/proc/$pid/io") {
        while (<$io>) {
            $entry->[2] += $1 if /^(?:read|write)_bytes:\s+(\d+)/;
        }
    }
    for my $fd (glob "/proc/$pid/fd/[0-9]*") {
        next unless (readlink($fd) // '') =~ m{^/dev/dri/};
        $fd =~ s{/fd/}{/fdinfo/};
        open my $info, '<', $fd or next;
        my ($card, $client, %time);
        while (<$info>) {
            $card = $1 if /^drm-pdev:\s+(\S+)/;
            $client = $1 if /^drm-client-id:\s+(\d+)/;
            $time{$1} = $2 if /^drm-engine-([^:]+):\s+(\d+)\s+ns/;
        }
        next unless defined $client;
        $card //= '';
        $engines->{"$card/$client/$_"} = $time{$_} for keys %time;
    }
}

# Keep cumulative CPU times per PID so completed processes never subtract work.
sub snapshot {
    my (%ticks, %engines);
    my $busy;
    if ($mac) {
        open my $ps, '-|', '/bin/ps', '-A', '-o', 'pid=,pgid=,time=,inblk=,oublk=' or return;
        while (<$ps>) {
            next unless /^\s*(\d+)\s+(\d+)\s+(?:(\d+):)?(\d+):([\d.]+)(?:\s+(\d+)\s+(\d+))?/;
            $ticks{$1} = [$2, ($3 || 0)*3600 + $4*60 + $5, defined $7 ? $6 + $7 : undef];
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
            linux_devices($pid, $ticks{$pid}, \%engines) if defined $worker && $v[2] == $worker;
        }
    }
    return unless %ticks;
    return [now(), $busy, \%ticks, \%engines];
}

my $previous = snapshot() or plain();
$worker = fork();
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

# Running groups never block on a reservation. When another group already
# uses this device, let the existing CPU pacing loop space out submissions.
my %lease;
sub contested {
    my ($name, $active) = @_;
    if (!$active) { delete $lease{$name}; return 0 }
    return 0 if $lease{$name};
    open my $file, '>>', "$pool/$name.lock" or return 0;
    return 1 unless flock($file, LOCK_EX | LOCK_NB);
    $lease{$name} = $file;
    return 0;
}

sub devices {
    my ($current, $elapsed, $io) = @_;
    my $rate = defined $io ? $io / $elapsed / ($mac ? 1 : 1048576) : undef;
    my $gpu;
    while (my ($key, $ns) = each %{$current->[3]}) {
        my $prior = $previous->[3]{$key};
        next unless defined $prior;
        $gpu = max($gpu // 0, min(100, ($ns - $prior) / (1e7 * $elapsed)));
    }
    my $reading = defined $rate && $rate >= ($mac ? 128 : 4);
    my $rendering = defined $gpu && $gpu >= 10;
    my $disk_busy = !$reserve_io && contested('io', $reading);
    my $gpu_busy = !$reserve_gpu && contested('gpu', $rendering);
    if ($reading && !$mac && open my $psi, '<', '/proc/pressure/io') {
        $disk_busy = 1 if <$psi> =~ /^some avg10=([\d.]+)/ && $1 >= 20;
    }
    if ($trace) {
        my $value = defined $rate ? sprintf('%.1f%s', $rate, $mac ? 'blocks/s' : 'MiB/s') : 'unknown';
        my $engine = defined $gpu ? sprintf('%.1f%%', $gpu) : 'unknown';
        my $yield = $disk_busy ? 'io' : $gpu_busy ? 'gpu' : 'none';
        warn "io=$value gpu=$engine yield=$yield\n";
    }
    return $disk_busy || $gpu_busy;
}

# Share spare CPU after allowing for the measured demand of quieter groups.
sub adjust {
    my ($current, $duty) = @_;
    my $elapsed = $current->[0] - $previous->[0];
    my $scale = $cores * $elapsed;
    my $io;
    my %active = members();
    my ($managed, $total) = (0, 0);
    my %usage;
    while (my ($pid, $entry) = each %{$current->[2]}) {
        my ($group, $time) = @$entry;
        my $old = $previous->[2]{$pid};
        my $used = max(0, $time - ($old ? $old->[1] : 0)) / $scale;
        if ($group == $worker && defined $entry->[2]) {
            $io += max(0, $entry->[2] - ($old ? ($old->[2] // 0) : 0));
        }
        $total += $used;
        $managed += $used if $active{$group};
        $usage{$group} += $used if $active{$group};
    }
    $total = ($current->[1] - $previous->[1]) / $scale unless $mac;
    my $yield = devices($current, $elapsed, $io);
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
    $next = min($next, 0.75) if $yield;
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
        %lease = ();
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
