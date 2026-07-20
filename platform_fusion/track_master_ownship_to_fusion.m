function ownshipFusion = track_master_ownship_to_fusion(ownshipState, refLlaDeg)
%TRACK_MASTER_OWNSHIP_TO_FUSION 构造当前时刻的固定参考 ENU 本机状态。
rotation = ecef_to_enu_rotation(refLlaDeg);
refEcef = lla_to_ecef(refLlaDeg);
ownshipFusion = struct();
ownshipFusion.positionEnu = rotation * ...
    (ownshipState.pos_ecef(:) - refEcef(:));
ownshipFusion.velocityEnu = rotation * ownshipState.vel_ecef(:);
if isfield(ownshipState, 'pos_lla')
    ownshipFusion.positionLlaDeg = ownshipState.pos_lla(:)';
else
    ownshipFusion.positionLlaDeg = refLlaDeg(:)';
end
end
