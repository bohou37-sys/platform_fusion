function cfg = recognition_v31_config()
% RECOGNITION_V31_CONFIG v3.1综合识别与威胁评估默认配置
%
% 该配置用于把独立算法包接入主仿真系统。后续如需完全复现外部
% integratedThreatData.mat 中的参数，可在这里替换标签、置信度和权重。

    cfg.labels.type = {'战斗机','螺旋桨机','直升机','导弹','无人机','民航','运输机','预警机'};
    cfg.labels.friendfoe = {'敌方','我方','未知'};
    cfg.labels.military = {'军用','民用','未知'};

    cfg.conf.radar = 0.55;
    cfg.conf.ground_radar = 0.65;
    cfg.conf.esm = 0.85;
    cfg.conf.iff = 0.80;
    cfg.conf.adsb = 0.95;
    cfg.conf.tcas = 0.60;
    cfg.conf.track = 0.35;

    cfg.threatConfig.label_names = {'距离','速度','接近率','高度','类型'};
    cfg.threatConfig.A = [ ...
        1,   2,   2,   3,   1; ...
        1/2, 1,   1,   2,   1/2; ...
        1/2, 1,   1,   2,   1/2; ...
        1/3, 1/2, 1/2, 1,   1/3; ...
        1,   2,   2,   3,   1];
    cfg.threatConfig.entropyData = [ ...
        0.90, 0.70, 0.80, 0.40, 0.85; ...
        0.65, 0.55, 0.50, 0.35, 0.60; ...
        0.35, 0.35, 0.25, 0.25, 0.30; ...
        0.15, 0.20, 0.10, 0.20, 0.15];
    cfg.threatConfig.baseUtility = [0.3, 0.3, 0.3, 0.3, 0.3];
    cfg.threatConfig.weightBlendAlpha = 0.6;

    cfg.threatConfig.typeThreatLabels = cfg.labels.type;
    cfg.threatConfig.typeThreatValues = [0.80, 0.35, 0.30, 1.00, 0.55, 0.10, 0.45, 0.65];

    cfg.threatConfig.friendfoeThreatLabels = cfg.labels.friendfoe;
    cfg.threatConfig.friendfoeThreatValues = [1.00, 0.05, 0.45];

    cfg.threatConfig.militaryThreatLabels = cfg.labels.military;
    cfg.threatConfig.militaryThreatValues = [1.00, 0.10, 0.45];
end
