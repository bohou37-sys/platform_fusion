function headers = blind_station_report_headers(packets, channels)
% BLIND_STATION_REPORT_HEADERS 从实际到达包提取每站最新报文头，包括空心跳。
% 输入packets为本步到达包、channels提供各站发送周期s；输出按站排序的
% station_id/packet_sequence/sample_time/station_interval_s结构数组。
% 同一步同站多包只取最大序号，与接收缓存合并语义一致；缺号不补票，
% 重复/逆序由竞争状态机拒绝。未知站直接报错；不读取报文目标真值或修改缓存。
headers=struct('station_id',{},'packet_sequence',{},'sample_time',{},'station_interval_s',{});
if isempty(packets),return;end
for sid=reshape(unique([packets.station_id]),1,[])
    rows=find([packets.station_id]==sid);[~,k]=max([packets(rows).sequence_number]);
    p=packets(rows(k));c=find([channels.station_id]==sid,1);
    assert(~isempty(c),'BlindAssociation:UnknownStation','盲区收到未配置站号。');
    headers(end+1)=struct('station_id',sid,'packet_sequence',p.sequence_number, ...
        'sample_time',p.sample_time,'station_interval_s',channels(c).interval); %#ok<AGROW>
end
end
