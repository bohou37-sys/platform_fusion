function env = create_environment(ground_radars, terrain)
% CREATE_ENVIRONMENT 创建环境实体 (地面雷达、地形等)
%
% 输入:
%   ground_radars - struct数组 (可选), 地面雷达站
%                   每个元素包含:
%                   .id       - 雷达站ID
%                   .pos_lla  - [lat, lon, alt] (deg/deg/m)
%                   .params   - 雷达参数struct (同sensor_params中的radar)
%   terrain       - struct (可选), 地形信息
%                   .type     - 地形类型 ('flat','hilly','mountainous')
%                   .max_alt  - 最大地形高度 (m)
%
% 输出:
%   env - struct, 环境实体结构体

    if nargin < 1 || isempty(ground_radars)
        env.ground_radars = [];
        env.n_ground_radars = 0;
    else
        env.ground_radars = ground_radars;
        env.n_ground_radars = length(ground_radars);
    end

    if nargin < 2 || isempty(terrain)
        env.terrain.type    = 'flat';
        env.terrain.max_alt = 0;
    else
        env.terrain = terrain;
    end

    % 地球参数 (WGS-84)
    env.earth.a  = 6378137.0;          % 长半轴 (m)
    env.earth.f  = 1/298.257223563;    % 扁率
    env.earth.b  = env.earth.a * (1 - env.earth.f); % 短半轴
    env.earth.e2 = 2*env.earth.f - env.earth.f^2;   % 第一偏心率平方

end
