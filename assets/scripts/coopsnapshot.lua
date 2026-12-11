-- Bounded application pages over Net's existing reliable channel.
-- A producer holds a frozen world revision, never an unbounded send queue.
local S={MAX_NODES=262144,MAX_EDITS=1048576,MAX_STRINGS=32*1024*1024}
function S.producer(state,edits,revision,token)
    return coroutine.create(function()
        coroutine.yield("begin",{revision=revision,token=token})
        local page,nodes,strings={},0,0
        local function emit(record)
            nodes=nodes+1
            assert(nodes<=S.MAX_NODES,"World snapshot has too many state entries")
            page[#page+1]=record
            if #page==32 then coroutine.yield("base",page);page={} end
        end
        local function walk(value,path,depth)
            assert(depth<=32,"World snapshot nesting limit exceeded")
            for key,v in pairs(value) do
                local p={};for i,k in ipairs(path) do p[i]=k end;p[#p+1]=key
                if type(v)=="table" then emit{path=p,kind="table"};walk(v,p,depth+1)
                elseif type(v)=="string" and #v>2048 then
                    strings=strings+#v;assert(strings<=S.MAX_STRINGS,"World snapshot string limit exceeded")
                    emit{path=p,kind="string"}
                    for offset=1,#v,2048 do
                        emit{path=p,kind="part",part=(offset-1)//2048+1,value=v:sub(offset,offset+2047),last=offset+2048>#v}
                    end
                else emit{path=p,kind="value",value=v} end
            end
        end
        walk(state,{},0)
        if #page>0 then coroutine.yield("base",page) end
        local cells,count={},0
        for key,chunk in pairs(edits) do for index,value in pairs(chunk) do
            count=count+1;assert(count<=S.MAX_EDITS,"World snapshot has too many edited cells")
            cells[#cells+1]={key,index,value}
            if #cells==128 then coroutine.yield("page",cells);cells={} end
        end end
        if #cells>0 then coroutine.yield("page",cells) end
        coroutine.yield("end",{revision=revision})
    end)
end
function S.apply(snapshot,records)
    assert(type(records)=="table" and #records<=32,"Invalid snapshot page")
    snapshot.nodes=snapshot.nodes or 0;snapshot.strings=snapshot.strings or 0
    for _,record in ipairs(records) do
        snapshot.nodes=snapshot.nodes+1;assert(snapshot.nodes<=S.MAX_NODES,"World snapshot entry limit exceeded")
        assert(type(record)=="table" and type(record.path)=="table" and #record.path>0 and #record.path<=32,"Invalid snapshot path")
        local parent=snapshot.state
        for i=1,#record.path-1 do
            parent=parent[record.path[i]];assert(type(parent)=="table","Invalid snapshot parent")
        end
        local key=record.path[#record.path]
        assert(type(key)=="string" or type(key)=="number" and key==key,"Invalid snapshot key")
        if record.kind=="table" or record.kind=="string" then parent[key]={}
        elseif record.kind=="value" then
            local t=type(record.value);assert(t=="number" or t=="string" or t=="boolean" or t=="nil","Invalid snapshot value")
            parent[key]=record.value
        elseif record.kind=="part" then
            assert(type(parent[key])=="table" and record.part==#parent[key]+1 and type(record.value)=="string" and #record.value<=2048,"Invalid snapshot string page")
            snapshot.strings=snapshot.strings+#record.value
            assert(snapshot.strings<=S.MAX_STRINGS,"World snapshot string limit exceeded")
            parent[key][record.part]=record.value
            if record.last then parent[key]=table.concat(parent[key]) end
        else error("Invalid snapshot record") end
    end
end
return S
