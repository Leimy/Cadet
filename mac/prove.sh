#!/bin/sh
# Run after mac/build.sh. The packaged desktop never invokes GNATprove.
set -eu
cd "$(dirname "$0")/.."
. ./env.sh
log=build/vz/prove.log
mkdir -p build/vz/proof
if ! gnatprove -Pmac/board/vz.gpr --subdirs=apple -j4 --mode=all --checks-as-errors=on \
        --report=all --level=2 --timeout=3 --no-inlining \
        -u start.adb space_loader.adb desktop.adb launch.adb warm_policy.adb warm_trial.adb ipc_trial.adb buffer_trial.adb revision_trial.adb page_spaces.adb tree_trial.adb deep_trial.adb page_trees.adb entropy.adb regions.adb machine.adb grants.adb network_start.adb network.adb farm.adb authorize.adb image_digest.adb reconcile.adb tiles.adb rays.adb ray_trial.adb paint_codec.adb \
           services.adb vsock.adb dma_trial.adb >"$log" 2>&1; then
    grep -A3 -E 'error:|medium:|high:|low:' "$log" || tail -20 "$log"
    exit 1
fi
grep 'Success: all checks proved' "$log"
# Verify coverage separately from the number of discharged obligations.
# Exclude only the named MMIO/barrier primitives and the replay actor's
# two imported EL0 runtime calls. Check every SPARK body in both units.
awk '
BEGIN {
    split("Entropy Network.Install Network.Open_Storage Network.Submit Authorize Authorize.Identity Authorize.Pad Image_Digest Reconcile Reconcile.Exchange Reconcile.Receipts Reconcile.Replay Reconcile.Finish Paint_Codec Paint_Codec.Number Paint_Codec.Pack Paint_Codec.Unpack Farm Farm.Pixel_Address Farm.Dispatch Farm.Drive Farm.Install Farm.Join Farm.Work Tiles Tiles.Compute Tiles.Colour Tiles.Coordinate Tiles.Escape Tiles.Paint Tiles.Render Tiles.Complete Ray_Trial Ray_Trial.Setup Ray_Trial.Run Ray_Trial.Worker Rays Rays.Centre Rays.Decode Rays.Clip Rays.Lit Rays.Minus Rays.Along Rays.Dot Rays.Root Rays.Unit Rays.Intersection Rays.Key Rays.Build Rays.Build.Expand Rays.Reciprocal Rays.Crosses Rays.Crosses.Slab Rays.Trace Rays.Sample Rays.Pixel Rays.Paint DMA_Trial DMA_Trial.Create DMA_Trial.Check_Late Vsock.Open Vsock.Begin_Reset Vsock.Poll_Reset Vsock.Scrub Vsock.Init Vsock.Configure Vsock.Describe Vsock.Post Vsock.Collect Vsock.Receive Vsock.Octet Vsock.Transmit Start Launch Network_Start Desktop.Open_Prompt Desktop.Resolve Desktop.Evaluate Desktop.Quiesce Space_Loader.Replacement Space_Loader.Replacement.Field Space_Loader.Replacement.Segment Space_Loader.Copy_Object Services.Schedule Warm_Policy Warm_Trial Warm_Trial.Select_Slot Warm_Trial.Receive Warm_Trial.Check_Header IPC_Trial.Mapping_Test Buffer_Trial.Drive Buffer_Trial.Exercise.Traffic Revision_Trial.Drive Revision_Trial.Produce Revision_Trial.Edit Revision_Trial.Reader Page_Spaces.Fork Page_Spaces.Put Page_Spaces.Get Page_Trees.Spare Page_Trees.Break_Even Page_Trees.Copy_Page Page_Trees.Pack Page_Trees.Compact Page_Trees.Redirect Page_Trees.Adapt Deep_Trial.Drive Deep_Trial.Drive.Fan_In Deep_Trial.Drive.Fold Deep_Trial.Drive.Chain Deep_Trial.Drive.One Page_Trees.Choose Page_Trees.Compare Page_Trees.Resolve Page_Trees.Combine Page_Trees.Install Page_Trees.Merge Page_Trees.Mount Page_Trees.Read Page_Trees.Publish Page_Trees.Release Page_Trees.Bind Page_Trees.Finish Tree_Trial.Drive Tree_Trial.Drive.Test_Merge Tree_Trial.Drive.Time_Reads Machine.Grant_Read Machine.Exchange Machine.Transfer Machine.Effective Machine.Choose Machine.Retire Machine.Collect Machine.Control Machine.Install Machine.Provision Regions.Extra Regions.Shared_Leaf Regions.Endow Regions.Board Machine.Prepare Machine.Reissue Services.Replace Services.Exchange Services.Serial Services.Serial.Transfer Services.Serial.Read_Word Services.Serial.Read_Page Services.Serial.Write_Page Regions.Descriptor", targets)
    for (i in targets) required[targets[i]]=1
}
$1 ~ /^(Vsock|Reconcile|Authorize)([.]|$)/ || ($1 in required) {
    if ($1 ~ /^Reconcile[.](Wait|Halt)$/ && /skipped;/) next
    if ($1 ~ /^Vsock[.](Clear|Fence|[RW](8|16|32|64))$/ && /skipped;/) next
    if (!/and 0 pragma Assume statements\) and proved/ || /skipped;/) {
        print "Incomplete SPARK coverage:", $0
        bad=1
    }
    delete required[$1]
}
END {
    for (name in required) { print "Missing proof:", name; bad=1 }
    if (bad) exit 1
    print "PASS SPARK coverage for warm boot decisions and init, ASID retirement, mapping and immutable revision, merge and compaction trials, entropy, vsock, serial page and console mapping, farm, admission, reconciliation, tiles, paint codec and raytracer"
}' build/vz/proof/apple/gnatprove/gnatprove.out
