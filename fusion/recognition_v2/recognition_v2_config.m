function cfg = recognition_v2_config()
% recognition_v2_config
% Default configuration for v2 D-S recognition and threat assessment.

    labels = struct();
    labels.type.codes = [1, 2, 3, 4, 5, 0];
    labels.type.names = {'战斗机', '非战斗机', '导弹', '舰船', '其它', '未知'};

    labels.friendfoe.codes = [1, 2, 3, 0];
    labels.friendfoe.names = {'敌方', '我方', '友方', '未知'};

    labels.military.codes = [1, 2, 0];
    labels.military.names = {'军用', '民用', '未知'};

    labels.interClass.codes = [1, 2, 3, 0];
    labels.interClass.names = {'空中目标', '海上目标', '陆地目标', '未知'};

    conf = struct();
    conf.Radar = 0.80;
    conf.ADS_B = 0.70;
    conf.EOIR = 0.75;
    conf.ESM = 0.70;
    conf.ADI = 0.65;
    conf.T_CAS = 0.65;
    conf.ground1 = 0.85;
    conf.ground2 = 0.85;
    conf.ground3 = 0.85;
    conf.ground4 = 0.85;
    conf.ground5 = 0.85;
    conf.ground6 = 0.85;
    conf.ground7 = 0.85;
    conf.ground8 = 0.85;
    conf.ground9 = 0.85;
    conf.ground10 = 0.85;
    conf.FusionTrack = 0.90;

    cfg = struct();
    cfg.recognitionConfig = struct('conf', conf, 'labels', labels);
    cfg.conf = conf;
    cfg.labels = labels;
    cfg.MaxBatch = 20;
    cfg.MaxHistory = 20;
    cfg.MaxThreatAge = 60;

    threatConfig = struct();
    threatConfig.label_names = {'类型', '敌我', '军民', '类间', '距离', '速度', '高度', '进攻角'};

    threatConfig.typeThreatLabels = [1, 2, 3, 4, 5, 0];
    threatConfig.typeThreatValues = [0.90, 0.60, 1.00, 0.80, 0.50, 0.50];

    threatConfig.friendfoeThreatLabels = [1, 2, 3, 0];
    threatConfig.friendfoeThreatValues = [1.00, 0.30, 0.60, 0.50];

    threatConfig.militaryThreatLabels = [1, 2, 0];
    threatConfig.militaryThreatValues = [1.00, 0.50, 0.50];

    threatConfig.interClassThreatLabels = [1, 2, 3, 0];
    threatConfig.interClassThreatValues = [1.00, 0.80, 0.70, 0.50];

    cfg.threatConfig = threatConfig;
end
