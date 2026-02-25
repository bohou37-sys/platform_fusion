function msg = log_message(level, module, message)
% LOG_MESSAGE 统一日志输出函数
%
% 输入:
%   level   - 字符串, 日志级别 ('INFO','WARN','ERROR','DEBUG')
%   module  - 字符串, 模块名称
%   message - 字符串, 日志消息
%
% 输出:
%   msg - 格式化的日志字符串

    timestamp = datestr(now, 'HH:MM:SS.FFF');
    msg = sprintf('[%s] [%s] [%s] %s', timestamp, level, module, message);
    fprintf('%s\n', msg);

end
