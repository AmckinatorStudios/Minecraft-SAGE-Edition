-- ---------------------------------------------------------------------------
-- blocks.lua — реестр блоков и предметов SAGE Craft.
--
-- Всё, что игра знает о блоке, — в одной записи: текстуры граней, как он
-- рисуется (глухой, вырез по альфе, полупрозрачный, крест), сколько света
-- даёт, чем и как долго ломается, что выпадает. Движок ничего из этого не
-- знает: для него это просто меши, текстура атласа и свой шейдер.
--
-- Номер блока — его место в мире (одно число в таблице участка), поэтому
-- номера не переставляются: сохранение мира хранит номера, а не имена.
-- ---------------------------------------------------------------------------
local B = {}

B.AIR = 0

-- draw: "solid" — глухой куб; "cutout" — куб с дырами (листва, стекло):
-- соседние грани не прячутся за ним; "cross" — два скрещённых квадрата
-- (трава, цветы); "liquid" — полупрозрачная жидкость, своя пачка рисования;
-- "torch" — тонкий столбик.
-- tool: чем ломать быстрее ("pickaxe", "shovel", "axe"); need — без какого
-- уровня инструмента блок НИЧЕГО не роняет (руда без кирки).
local defs = {
    {id = 1,  name = "stone",        title = "Stone",            tex = "stone", hard = 1.5, tool = "pickaxe", need = 1, drop = "cobblestone"},
    {id = 2,  name = "grass",        title = "Grass Block",              top = "grass_top!", side = "grass_side", snowed = "grass_side_snowed", bottom = "dirt", hard = 0.6, tool = "shovel", drop = "dirt"},
    {id = 3,  name = "dirt",         title = "Dirt",             tex = "dirt", hard = 0.5, tool = "shovel"},
    {id = 4,  name = "cobblestone",  title = "Cobblestone",          tex = "cobblestone", hard = 2.0, tool = "pickaxe", need = 1},
    {id = 5,  name = "planks",       title = "Oak Planks",             tex = "planks_oak", hard = 2.0, tool = "axe"},
    {id = 6,  name = "log",          title = "Oak Log",            top = "log_oak_top", side = "log_oak", hard = 2.0, tool = "axe"},
    {id = 7,  name = "leaves",       title = "Oak Leaves",            tex = "leaves_oak!", draw = "cutout", hard = 0.2, drop = "none", opacityLight = 1},
    {id = 8,  name = "sand",         title = "Sand",             tex = "sand", hard = 0.5, tool = "shovel", falls = true},
    {id = 9,  name = "gravel",       title = "Gravel",            tex = "gravel", hard = 0.6, tool = "shovel", falls = true, flint = 0.1},
    {id = 10, name = "bedrock",      title = "Bedrock",   tex = "bedrock", hard = -1},
    {id = 11, name = "water",        title = "Water",              tex = "water_still", draw = "liquid", hard = -1, opacityLight = 2, solid = false},
    {id = 12, name = "glass",        title = "Glass",            tex = "glass", draw = "cutout", hard = 0.3, drop = "none", opacityLight = 0, fixtureFaces = 2},
    {id = 13, name = "coal_ore",     title = "Coal Ore",     tex = "coal_ore", hard = 3.0, tool = "pickaxe", need = 1, drop = "coal", xp = {0, 2}},
    {id = 14, name = "iron_ore",     title = "Iron Ore",     tex = "iron_ore", hard = 3.0, tool = "pickaxe", need = 2},
    {id = 15, name = "gold_ore",     title = "Gold Ore",      tex = "gold_ore", hard = 3.0, tool = "pickaxe", need = 3},
    {id = 16, name = "diamond_ore",  title = "Diamond Ore",     tex = "diamond_ore", hard = 3.0, tool = "pickaxe", need = 3, drop = "diamond", xp = {3, 7}},
    {id = 17, name = "brick",        title = "Bricks",            tex = "brick", hard = 2.0, tool = "pickaxe", need = 1},
    {id = 18, name = "stonebrick",   title = "Stone Bricks",   tex = "stonebrick", hard = 1.5, tool = "pickaxe", need = 1},
    {id = 19, name = "glowstone",    title = "Glowstone",       tex = "glowstone", hard = 0.3, light = 15},
    {id = 20, name = "torch",        title = "Torch",             tex = "torch_on", draw = "torch", hard = 0, light = 14, solid = false, opacityLight = 0},
    {id = 21, name = "sandstone",    title = "Sandstone",          top = "sandstone_top", side = "sandstone_normal", bottom = "sandstone_bottom", hard = 0.8, tool = "pickaxe", need = 1},
    {id=215,name="double_grass",title="Double Tall Grass",tex="double_plant_grass_bottom!",top="double_plant_grass_top!",draw="cross",hard=0,solid=false,opacityLight=0,drop="none"},
    {id = 22, name = "tallgrass",    title = "Tall Grass",     tex = "tallgrass!", draw = "cross", hard = 0, solid = false, opacityLight = 0, drop = "none"},
    {id = 23, name = "rose",         title = "Rose",              tex = "flower_rose", draw = "cross", hard = 0, solid = false, opacityLight = 0},
    {id = 24, name = "dandelion",    title = "Dandelion",         tex = "flower_dandelion", draw = "cross", hard = 0, solid = false, opacityLight = 0},
    {id = 25, name = "crafting_table", title = "Crafting Table",         top = "crafting_table_top", side = "crafting_table_side", front = "crafting_table_front", bottom = "planks_oak", hard = 2.5, tool = "axe"},
    -- facing — лицевая сторона по метаданным (см. B.frontSide/B.placeMeta).
    {id = 26, name = "furnace",       facing = "furnace",      title = "Furnace",              top = "furnace_top", side = "furnace_side", front = "furnace_front_off", bottom = "furnace_top", hard = 3.5, tool = "pickaxe", need = 1},
    {id = 27, name = "obsidian",     title = "Obsidian",          tex = "obsidian", hard = 50, tool = "pickaxe", need = 4},
    {id = 28, name = "snow",         title = "Snow",              tex = "snow", hard = 0.2, tool = "shovel"},
    {id = 29, name = "ice",          title = "Ice",               tex = "ice", draw = "cutout", hard = 0.5, tool = "pickaxe", drop = "none", opacityLight = 2},
    {id = 30, name = "clay",         title = "Clay",             tex = "clay", hard = 0.6, tool = "shovel"},
    {id = 31, name = "birch_log",    title = "Birch Log",  top = "log_birch_top", side = "log_birch", hard = 2.0, tool = "axe"},
    {id = 32, name = "birch_leaves", title = "Birch Leaves",  tex = "leaves_birch!", draw = "cutout", hard = 0.2, drop = "none", opacityLight = 1},
    {id = 33, name = "birch_planks", title = "Birch Planks",   tex = "planks_birch", hard = 2.0, tool = "axe"},
    {id = 34, name = "bookshelf",    title = "Bookshelf",      top = "planks_oak", side = "bookshelf", hard = 1.5, tool = "axe"},
    {id = 35, name = "wool",         title = "White Wool",            tex = "wool_colored_white", hard = 0.8},
    {id = 36, name = "red_wool",     title = "Red Wool",    tex = "wool_colored_red", hard = 0.8},
    {id = 37, name = "blue_wool",    title = "Blue Wool",      tex = "wool_colored_blue", hard = 0.8},
    {id = 38, name = "yellow_wool",  title = "Yellow Wool",     tex = "wool_colored_yellow", hard = 0.8},
    {id = 39, name = "green_wool",   title = "Green Wool",    tex = "wool_colored_green", hard = 0.8},
    {id = 40, name = "mossy_cobblestone", title = "Mossy Cobblestone", tex = "cobblestone_mossy", hard = 2.0, tool = "pickaxe", need = 1},
    {id = 41, name = "cactus",       title = "Cactus",            top = "cactus_top", side = "cactus_side", bottom = "cactus_bottom", draw = "cutout", hard = 0.4, itemBox = {1/16,0,1/16,15/16,1,15/16}, opacityLight = 0},
    {id = 42, name = "pumpkin",       facing = "pumpkin",      title = "Pumpkin",             top = "pumpkin_top", side = "pumpkin_side", front = "pumpkin_face_off", bottom = "pumpkin_top", hard = 1.0, tool = "axe"},
    {id = 43, name = "coal_block",   title = "Block of Coal",     tex = "coal_block", hard = 5.0, tool = "pickaxe", need = 1},
    {id = 44, name = "iron_block",   title = "Block of Iron",     tex = "iron_block", hard = 5.0, tool = "pickaxe", need = 2},
    {id = 45, name = "gold_block",   title = "Block of Gold",      tex = "gold_block", hard = 3.0, tool = "pickaxe", need = 3},
    {id = 46, name = "diamond_block", title = "Block of Diamond",    tex = "diamond_block", hard = 5.0, tool = "pickaxe", need = 3},
    -- Горящая печь: та же печь, пока в ней огонь (furnace.lua меняет блок
    -- туда и обратно). Светит и роняет обычную печь.
    -- Руды 1.7.10: красная пыль (4–5 штук), лазурит (4–8), изумруд (1).
    -- Опыт — случайно в пределах, как в оригинале.
    {id = 48, name = "redstone_ore", title = "Redstone Ore", tex = "redstone_ore", hard = 3.0, tool = "pickaxe", need = 3, drop = "redstone", count = {4, 5}, xp = {1, 5}},
    {id = 76, name = "lit_redstone_ore", title = "Redstone Ore", tex = "redstone_ore", hard = 3.0, tool = "pickaxe", need = 3,
     light = 9, drop = "redstone", count = {4, 5}, xp = {1, 5}, item = "redstone_ore", hidden = true},
    {id = 49, name = "lapis_ore",    title = "Lapis Lazuli Ore", tex = "lapis_ore", hard = 3.0, tool = "pickaxe", need = 2, drop = "lapis_lazuli", count = {4, 8}, xp = {2, 5}},
    {id = 50, name = "emerald_ore",  title = "Emerald Ore", tex = "emerald_ore", hard = 3.0, tool = "pickaxe", need = 3, drop = "emerald", xp = {3, 7}},
    -- Сахарный тростник (WorldGenReed): у воды, крестом; из него бумага.
    {id = 51, name = "reeds",        title = "Sugar Canes", tex = "reeds", draw = "cross", hard = 0, solid = false, opacityLight = 0},
    -- Породы 1.7.10 (log/log2, leaves/leaves2, sapling, planks): ель, тропическое
    -- дерево, акация, тёмный дуб. Листва роняет саженцы и яблоки (plants.lua).
    {id = 52, name = "spruce_log",   title = "Spruce Wood",   top = "log_spruce_top", side = "log_spruce", hard = 2.0, tool = "axe"},
    {id = 53, name = "jungle_log",   title = "Jungle Wood",   top = "log_jungle_top", side = "log_jungle", hard = 2.0, tool = "axe"},
    {id = 54, name = "acacia_log",   title = "Acacia Wood",   top = "log_acacia_top", side = "log_acacia", hard = 2.0, tool = "axe"},
    {id = 55, name = "dark_oak_log", title = "Dark Oak Wood", top = "log_big_oak_top", side = "log_big_oak", hard = 2.0, tool = "axe"},
    {id = 56, name = "spruce_leaves",   title = "Spruce Leaves",   tex = "leaves_spruce!", draw = "cutout", hard = 0.2, drop = "none", opacityLight = 1},
    {id = 57, name = "jungle_leaves",   title = "Jungle Leaves",   tex = "leaves_jungle!", draw = "cutout", hard = 0.2, drop = "none", opacityLight = 1},
    {id = 58, name = "acacia_leaves",   title = "Acacia Leaves",   tex = "leaves_acacia!", draw = "cutout", hard = 0.2, drop = "none", opacityLight = 1},
    {id = 59, name = "dark_oak_leaves", title = "Dark Oak Leaves", tex = "leaves_big_oak!", draw = "cutout", hard = 0.2, drop = "none", opacityLight = 1},
    {id = 60, name = "oak_sapling",      title = "Oak Sapling",      tex = "sapling_oak", draw = "cross", hard = 0, solid = false, opacityLight = 0},
    {id = 61, name = "spruce_sapling",   title = "Spruce Sapling",   tex = "sapling_spruce", draw = "cross", hard = 0, solid = false, opacityLight = 0},
    {id = 62, name = "birch_sapling",    title = "Birch Sapling",    tex = "sapling_birch", draw = "cross", hard = 0, solid = false, opacityLight = 0},
    {id = 63, name = "jungle_sapling",   title = "Jungle Sapling",   tex = "sapling_jungle", draw = "cross", hard = 0, solid = false, opacityLight = 0},
    {id = 64, name = "acacia_sapling",   title = "Acacia Sapling",   tex = "sapling_acacia", draw = "cross", hard = 0, solid = false, opacityLight = 0},
    {id = 65, name = "dark_oak_sapling", title = "Dark Oak Sapling", tex = "sapling_roofed_oak", draw = "cross", hard = 0, solid = false, opacityLight = 0},
    {id = 66, name = "spruce_planks",   title = "Spruce Wood Planks",   tex = "planks_spruce", hard = 2.0, tool = "axe"},
    {id = 67, name = "jungle_planks",   title = "Jungle Wood Planks",   tex = "planks_jungle", hard = 2.0, tool = "axe"},
    {id = 68, name = "acacia_planks",   title = "Acacia Wood Planks",   tex = "planks_acacia", hard = 2.0, tool = "axe"},
    -- Дверь (BlockDoor): две половины, метаданные — door.lua; рисуется
    -- мешером по коробке полотна (renderBlockDoor). Не глухая, свет пропускает,
    -- роняет предмет «дверь» (нижняя половина).
    {id = 70, name = "door_wood",    title = "Wooden Door", tex = "door_wood_lower", upper = "door_wood_upper", draw = "door", hard = 3.0, tool = "axe", solid = false, materialSolid = true, opacityLight = 0, drop = "wooden_door", item = "wooden_door", hidden = true},
    -- Лестница (BlockLadder): плоская картинка на стене, метаданные — сторона
    -- (ladder.lua), лезут по ней (player.lua).
    {id = 71, name = "ladder",       title = "Ladder", tex = "ladder", draw = "ladder", hard = 0.4, tool = "axe", solid = false, opacityLight = 0},
    -- Люк (BlockTrapDoor): плита 3/16 на боковой грани блока, метаданные —
    -- trapdoor.lua; в инвентаре и в руке — тонкая плита (setBlockBoundsForItemRender).
    {id = 72, name = "trapdoor",     title = "Trapdoor", tex = "trapdoor", draw = "trapdoor", hard = 3.0, tool = "axe", solid = false, materialSolid = true, opacityLight = 0, itemBox = {0, 0.40625, 0, 1, 0.59375, 1}},
    -- Грядка (BlockFarmland): верх на 15/16 блока, сухая или влажная по
    -- метаданным 0..7 (влажность), бока и низ — земля; столкновение — полный
    -- куб (как у 1.7.10), роняет землю. Свет пропускает (верх читает клетку
    -- над собой), грани соседей рядом с ней не прячутся.
    {id = 73, name = "farmland",     title = "Farmland", top = "farmland_dry", wet = "farmland_wet", side = "dirt", bottom = "dirt", draw = "farmland", hard = 0.6, tool = "shovel", drop = "dirt", opacityLight = 0, itemBox = {0, 0, 0, 1, 0.9375, 1}, hidden = true},
    -- Пшеница (BlockCrops): стадии 0..7 в метаданных, картинка стадии —
    -- четыре плоскости «решёткой» (renderBlockCrops); столкновения нет.
    {id=209,name="granite",title="Granite",tex="stone_granite",hard=1.5,tool="pickaxe",need=1},
    {id=210,name="diorite",title="Diorite",tex="stone_diorite",hard=1.5,tool="pickaxe",need=1},
    {id=211,name="andesite",title="Andesite",tex="stone_andesite",hard=1.5,tool="pickaxe",need=1},
    {id=212,name="dead_bush",title="Dead Bush",tex="deadbush",draw="cross",hard=0,solid=false,opacityLight=0},
    {id=213,name="brown_mushroom",title="Brown Mushroom",tex="mushroom_brown",draw="cross",hard=0,solid=false,opacityLight=0},
    {id=214,name="red_mushroom",title="Red Mushroom",tex="mushroom_red",draw="cross",hard=0,solid=false,opacityLight=0},
    {id = 208, name = "grass_path", title = "Grass Path", top = "grass_path_top",
     side = "grass_path_side", bottom = "dirt", draw = "farmland", hard = 0.65,
     tool = "shovel", drop = "dirt", opacityLight = 0, itemBox = {0,0,0,1,15/16,1}},
    {id = 74, name = "wheat_crop",   title = "Crops", tex = "wheat_stage_7", draw = "crops", hard = 0, solid = false, opacityLight = 0, drop = "none", hidden = true,
     stages = {"wheat_stage_0", "wheat_stage_1", "wheat_stage_2", "wheat_stage_3", "wheat_stage_4", "wheat_stage_5", "wheat_stage_6", "wheat_stage_7"}},
    -- Сундук (BlockChest): рисуется моделью (chest.lua, chestmodel.lua), а не
    -- мешем участка; метаданные — сторона лица 2..5; коробка 14/16 × 14/16.
    {id = 77, name = "snow_layer", title = "Snow Layer", tex = "snow", draw = "snow_layer", materialSolid = false,
     hard = 0.1, tool = "shovel", need = 1, drop = "snowball", opacityLight = 0,
     itemBox = {0,0,0,1,1/8,1}},
    {id = 75, name = "chest",        title = "Chest", tex = "planks_oak", draw = "chest", hard = 2.5, tool = "axe", opacityLight = 0, chestFaces = true, itemBox = {0, 0, 0, 1, 0.875, 1}},
    {id = 69, name = "dark_oak_planks", title = "Dark Oak Wood Planks", tex = "planks_big_oak", hard = 2.0, tool = "axe"},
    {id = 47, name = "lit_furnace",   facing = "furnace",  title = "Furnace",              top = "furnace_top", side = "furnace_side", front = "furnace_front_on", bottom = "furnace_top", hard = 3.5, tool = "pickaxe", need = 1, light = 13, drop = "furnace"},
}

-- Предметы, которые не ставятся в мир. Номера — с 256, чтобы не пересечься с
-- блоками: в ячейке инвентаря лежит просто число.
-- tool — вид инструмента, tier — уровень (1 дерево … 4 алмаз), speed — во
-- сколько раз быстрее рук на «своём» блоке.
local items = {
    {id = 325, name = "bucket",       title = "Bucket",       tex = "bucket_empty", stack = 16},
    {id = 326, name = "water_bucket", title = "Water Bucket", tex = "bucket_water", stack = 1},
    {id = 341, name = "snowball", title = "Snowball", tex = "snowball", stack = 64},
    {id = 256, name = "stick",           title = "Stick",              tex = "stick"},
    {id = 257, name = "coal",            title = "Coal",              tex = "coal"},
    {id = 258, name = "diamond",         title = "Diamond",              tex = "diamond"},
    {id = 259, name = "iron_ingot",      title = "Iron Ingot",    tex = "iron_ingot"},
    {id = 260, name = "gold_ingot",      title = "Gold Ingot",     tex = "gold_ingot"},
    {id = 261, name = "apple",           title = "Apple",             tex = "apple", food = 4, sat = 0.3},
    -- Свинина (ItemFood 1.7.10): сырая — 3 и насыщение ×0.3, жареная — 8 и ×0.8;
    -- морковь (ItemSeedFood) — 3 и ×0.6, ею кормят свиней (размножение,
    -- приманка); морковь на удочке — приманка (руль седла — без седла).
    {id = 299, name = "porkchop_raw",    title = "Raw Porkchop",     tex = "porkchop_raw", food = 3, sat = 0.3},
    {id = 300, name = "porkchop_cooked", title = "Cooked Porkchop",  tex = "porkchop_cooked", food = 8, sat = 0.8},
    {id = 301, name = "carrot",          title = "Carrot",           tex = "carrot", food = 3, sat = 0.6},
    {id = 302, name = "carrot_on_a_stick", title = "Carrot on a Stick", tex = "carrot_on_a_stick", stack = 1},
    {id = 262, name = "flint",           title = "Flint",            tex = "flint"},
    {id = 263, name = "redstone",        title = "Redstone",         tex = "redstone_dust"},
    {id = 264, name = "lapis_lazuli",    title = "Lapis Lazuli",     tex = "dye_powder_blue"},
    {id = 265, name = "emerald",         title = "Emerald",          tex = "emerald"},
    -- Использование (ПКМ, как в 1.7.10): еда и питьё — 32 тика, лук — натяжение,
    -- меч — защита. full3d — инструмент держится «как палка» (Item.isFull3D).
    {id = 266, name = "bow",             title = "Bow",              tex = "bow_standby", bow = true, stack = 1},
    {id = 267, name = "arrow",           title = "Arrow",            tex = "arrow"},
    {id = 268, name = "string",          title = "String",           tex = "string"},
    {id = 269, name = "glass_bottle",    title = "Glass Bottle",     tex = "potion_bottle_empty"},
    {id = 286, name = "potion",          title = "Water Bottle",     tex = "water_bottle", drink = true, stack = 1},
    {id = 287, name = "paper",           title = "Paper",            tex = "paper"},
    -- Компас и часы — полосы кадров (frames), кадр — по стрелке (needle.lua).
    {id = 288, name = "compass",         title = "Compass",          tex = "compass", frames = 32},
    {id = 298, name = "clock",           title = "Clock",            tex = "clock", frames = 64},
    {id = 289, name = "empty_map",       title = "Empty Map",        tex = "map_empty"},
    -- Семена (ItemSeeds): ПКМ по верху грядки — пшеница (crops.lua).
    {id = 294, name = "wheat_seeds",     title = "Seeds",            tex = "seeds_wheat", plants = "wheat_crop"},
    {id = 303, name = "wheat",           title = "Wheat",            tex = "wheat"},
    {id = 320, name = "bread",           title = "Bread",            tex = "bread", food = 5, sat = 0.6},
    -- Мотыги (ItemHoe): ПКМ по земле или траве — грядка, износ 1 за вспашку.
    -- Прочность — ToolMaterial 1.7.10 (uses = maxUses + 1, как у остальных).
    {id = 304, name = "wood_hoe",        title = "Wooden Hoe",       tex = "wood_hoe",        tool = "hoe", tier = 1, uses = 60},
    {id = 305, name = "stone_hoe",       title = "Stone Hoe",        tex = "stone_hoe",       tool = "hoe", tier = 2, uses = 132},
    {id = 306, name = "iron_hoe",        title = "Iron Hoe",         tex = "iron_hoe",        tool = "hoe", tier = 3, uses = 251},
    {id = 307, name = "gold_hoe",        title = "Golden Hoe",       tex = "gold_hoe",        tool = "hoe", tier = 1, uses = 33},
    {id = 308, name = "diamond_hoe",     title = "Diamond Hoe",      tex = "diamond_hoe",     tool = "hoe", tier = 4, uses = 1562},
    -- Костная мука (dye 15): ускоряет рост саженца (ItemDye.applyBonemeal).
    {id = 295, name = "bone_meal",       title = "Bone Meal",        tex = "dye_powder_white"},
    -- Ножницы: листва и трава — целым блоком (BlockLeaves/BlockTallGrass.harvestBlock).
    -- Дверь (ItemDoor): ставит блок door_wood — две половины.
    -- Стопка 64 — иначе рецепт на 3 двери не уместился бы в одну стопку
    -- (у 1.7.10 дверь не складывалась, а рецепт давал одну).
    {id = 297, name = "wooden_door",     title = "Wooden Door",      tex = "door_wood", stack = 64, places = "door_wood"},
    {id = 296, name = "shears",          title = "Shears",           tex = "shears", stack = 1, uses = 238, shears = true},
    {id = 290, name = "filled_map",      title = "Map",              tex = "map_filled", map = true, stack = 1},
    -- Кадры натяжения лука (ItemBow.getItemIconForUseDuration) — только картинки.
    {id = 291, name = "bow_pulling_0",   title = "Bow", tex = "bow_pulling_0", hidden = true, stack = 1},
    {id = 292, name = "bow_pulling_1",   title = "Bow", tex = "bow_pulling_1", hidden = true, stack = 1},
    {id = 293, name = "bow_pulling_2",   title = "Bow", tex = "bow_pulling_2", hidden = true, stack = 1},
    {id = 270, name = "wood_pickaxe",    title = "Wooden Pickaxe",   tex = "wood_pickaxe",    tool = "pickaxe", tier = 1, speed = 2,  uses = 60},
    {id = 271, name = "stone_pickaxe",   title = "Stone Pickaxe",     tex = "stone_pickaxe",   tool = "pickaxe", tier = 2, speed = 4,  uses = 132},
    {id = 272, name = "iron_pickaxe",    title = "Iron Pickaxe",     tex = "iron_pickaxe",    tool = "pickaxe", tier = 3, speed = 6,  uses = 251},
    {id = 273, name = "diamond_pickaxe", title = "Diamond Pickaxe",     tex = "diamond_pickaxe", tool = "pickaxe", tier = 4, speed = 8,  uses = 1562},
    {id = 274, name = "wood_shovel",     title = "Wooden Shovel",  tex = "wood_shovel",     tool = "shovel",  tier = 1, speed = 2,  uses = 60},
    {id = 275, name = "stone_shovel",    title = "Stone Shovel",    tex = "stone_shovel",    tool = "shovel",  tier = 2, speed = 4,  uses = 132},
    {id = 276, name = "iron_shovel",     title = "Iron Shovel",    tex = "iron_shovel",     tool = "shovel",  tier = 3, speed = 6,  uses = 251},
    {id = 277, name = "diamond_shovel",  title = "Diamond Shovel",    tex = "diamond_shovel",  tool = "shovel",  tier = 4, speed = 8,  uses = 1562},
    {id = 278, name = "wood_axe",        title = "Wooden Axe",   tex = "wood_axe",        tool = "axe",     tier = 1, speed = 2,  uses = 60},
    {id = 279, name = "stone_axe",       title = "Stone Axe",     tex = "stone_axe",       tool = "axe",     tier = 2, speed = 4,  uses = 132},
    {id = 280, name = "iron_axe",        title = "Iron Axe",     tex = "iron_axe",        tool = "axe",     tier = 3, speed = 6,  uses = 251},
    {id = 281, name = "diamond_axe",     title = "Diamond Axe",     tex = "diamond_axe",     tool = "axe",     tier = 4, speed = 8,  uses = 1562},
    {id = 282, name = "wood_sword",      title = "Wooden Sword",     tex = "wood_sword",      tool = "sword",   tier = 1, speed = 1.5, uses = 60},
    {id = 283, name = "stone_sword",     title = "Stone Sword",       tex = "stone_sword",     tool = "sword",   tier = 2, speed = 1.5, uses = 132},
    {id = 284, name = "iron_sword",      title = "Iron Sword",       tex = "iron_sword",      tool = "sword",   tier = 3, speed = 1.5, uses = 251},
    {id = 285, name = "diamond_sword",   title = "Diamond Sword",       tex = "diamond_sword",   tool = "sword",   tier = 4, speed = 1.5, uses = 1562},
}

-- Stable custom IDs; previous block IDs and world format are unchanged.
B.shapeMaterials = {"stone","sandstone","cobblestone","brick","stonebrick",
    "planks","spruce_planks","birch_planks","jungle_planks","acacia_planks","dark_oak_planks",
    "nether_brick","quartz"}
B.logMaterials={"log","birch_log","spruce_log","jungle_log","acacia_log","dark_oak_log"}
defs[#defs+1]={id=110,name="glass_pane",title="Glass Pane",tex="glass_pane_face",top="glass_pane_top",draw="pane",hard=0.3,drop="none"}
defs[#defs+1]={id=111,name="iron_bars",title="Iron Bars",tex="iron_bars",draw="pane",hard=5,tool="pickaxe",need=1}
-- Fence IDs occupy an unused range; save format and old IDs stay unchanged.
B.fenceWoods={
    {"oak","planks","Oak"},{"spruce","spruce_planks","Spruce"},{"birch","birch_planks","Birch"},
    {"jungle","jungle_planks","Jungle"},{"acacia","acacia_planks","Acacia"},{"dark_oak","dark_oak_planks","Dark Oak"}
}
local noFence={pumpkin=true,lit_pumpkin=true,melon=true,barrier=true}
for _,d in ipairs(defs) do if noFence[d.name] then d.noFenceConnect=true end end
for i,w in ipairs(B.fenceWoods) do
    local tex="planks_"..(w[1]=="dark_oak" and "big_oak" or w[1])
    for j,kind in ipairs({"fence","fence_gate"}) do
        defs[#defs+1]={id=111+(i-1)*2+j,name=w[1].."_"..kind,title=w[3]..(j==1 and " Fence" or " Fence Gate"),
            tex=tex,draw=kind,hard=2.0,tool="axe",sound="wood",fixtureFaces=j==1 and 2 or nil}
    end
end
local logMaterial={}
for _,name in ipairs(B.logMaterials) do
    logMaterial[name]=true
    B.shapeMaterials[#B.shapeMaterials+1]=name
end
local bases = {}
for _, d in ipairs(defs) do bases[d.name]=d end
for i,name in ipairs(B.shapeMaterials) do
    local d=bases[name]
    if d then
        for j, variant in ipairs({"slab","vertical","stairs"}) do
            if variant~="stairs" or name~="stone" and not logMaterial[name] then
                local b={}
                for k,v in pairs(d) do b[k]=v end
                b.id=400+(i-1)*3+(j-1)
                b.name=name..(variant=="vertical" and "_vertical_slab" or "_"..variant)
                b.title=d.title..({slab=" Slab", vertical=" Vertical Slab", stairs=" Stairs"})[variant]
                b.base=name; b.shape=variant; b.draw="shape"; b.drop=nil
                b.logSlab=logMaterial[name] == true
                defs[#defs+1]=b
            end
        end
    end
end
B.byId = {}
B.byName = {}
B.list = {}        -- блоки по порядку номеров (для каталога и иконок)
B.itemList = {}

-- Быстрые таблицы по номеру: их читает построитель мешей и свет в самых
-- горячих циклах, поэтому это плоские массивы чисел/булевых, а не поля записей.
B.opaque = {}      -- глухой куб: прячет соседние грани и не пропускает свет
B.solid = {}       -- твёрдый для ходьбы
B.doubleShape = {}
B.drawKind = {}    -- 0 нет, 1 куб, 2 вырез, 3 крест, 4 жидкость, 5 факел
B.emit = {}        -- свет блока 0..15
B.absorb = {}      -- сколько свет теряет, проходя сквозь (1 — воздух)
B.facing = {}     -- [id] = true — лицевая сторона по метаданным (печь, тыква)
B.faceTile = {}    -- [id] = {верх, низ, север, юг, запад, восток} — номера плиток атласа

local KIND = {solid = 1, cutout = 2, cross = 3, liquid = 4, torch = 5, door = 6, ladder = 7, trapdoor = 8, farmland = 9, crops = 10, chest = 11, shape = 12, snow_layer = 13, pane = 14, fence=15, fence_gate=16}

for i = 0, 1023 do
    B.opaque[i] = false
    B.solid[i] = false
    B.drawKind[i] = 0
    B.emit[i] = 0
    B.absorb[i] = 1
end

for _, d in ipairs(defs) do
    d.draw = d.draw or "solid"
    d.isBlock = true
    d.stack = 64
    B.byId[d.id] = d
    B.byName[d.name] = d
    B.list[#B.list + 1] = d
    assert(not B.drawKind[d.id] or B.drawKind[d.id]==0,"duplicate block ID "..d.id)
    B.drawKind[d.id] = KIND[d.draw]
    if d.shape=="slab" or d.shape=="vertical" then B.doubleShape[d.id]=true end
    B.opaque[d.id] = d.draw == "solid"
    B.solid[d.id] = d.solid ~= false and d.draw ~= "cross" and d.draw ~= "crops"
    B.emit[d.id] = d.light or 0
    B.facing[d.id] = d.facing ~= nil
    if d.draw == "solid" then B.absorb[d.id] = 15
    else B.absorb[d.id] = 1 + (d.opacityLight or 0) end
end

-- Internal world-only IDs. The ordered pair stays in the existing 10-bit
-- block ID, while metadata describes the plane and which half is first.
-- Use the stable slab ID offsets, not atlas or registration order.
local mixedLookup={}
local function pairKey(a,b) return a*1024+b end
function B.mixedId(first,second) return mixedLookup[pairKey(first,second)] end
B.mixed={}
local nextExtended=820
for i=0,#B.shapeMaterials-1 do for j=0,#B.shapeMaterials-1 do
    local a,b=B.byId[400+i*3],B.byId[400+j*3]
    if i~=j and a and b then
        -- Keep every legacy (0..12) pair at its old ID. New pairs use a
        -- separate allocated range without expanding the world format.
        local id
        if i<=12 and j<=12 then id=600+i*16+j
        else id=nextExtended;nextExtended=nextExtended+1 end
        assert(id<1024 and not B.byId[id])
        mixedLookup[pairKey(a.id,b.id)]=id
        local harder = (a.hard or 0) >= (b.hard or 0) and a or b
        B.mixed[id]={a.id,b.id}
        B.byId[id]={id=id, name="mixed_slab", title=a.title.." + "..b.title,
            shape="mixed", draw="shape", hard=harder.hard, tool=harder.tool, need=harder.need,
            tex=a.tex, sound=a.sound, stack=64}
        B.drawKind[id], B.solid[id], B.opaque[id], B.absorb[id]=12,true,true,15
    end
end end

-- Группы для листвы и деревьев (plants.lua, trees.lua): что держит листву
-- (бревно), что листва, что саженец и какой породы.
B.isLog, B.isLeaves, B.isSapling = {}, {}, {}
B.sapling = {}      -- [id саженца] = порода
for _,n in ipairs(B.logMaterials) do B.isLog[B.byName[n].id]=true end

-- 0 (including old saves/worldgen): stands along Y. A side click
-- chooses the axis it points out from, independently of player yaw.
function B.logMeta(nx,ny,nz)
    return nx~=0 and 4 or nz~=0 and 8 or 0
end
function B.logAxis(meta)
    local axis=(meta or 0)&12
    return axis==4 and 1 or axis==8 and 3 or 2
end
-- A vertical log slab is the same half-log rotated by a quarter turn:
-- the wood axis is perpendicular to the two full-height cut faces.
function B.logSlabAxis(id,meta)
    local d=B.byId[id]
    if not d or not d.logSlab then return nil end
    if d.shape~="vertical" then return 2 end
    return ((meta or 0)&2)==0 and 1 or 3
end

function B.logTile(tiles,meta,axis)
    return axis==B.logAxis(meta) and tiles.top or tiles.side
end

for _, n in ipairs({"leaves", "birch_leaves", "spruce_leaves", "jungle_leaves", "acacia_leaves", "dark_oak_leaves"}) do
    B.isLeaves[B.byName[n].id] = true
end
for kind, n in pairs({oak = "oak_sapling", spruce = "spruce_sapling", birch = "birch_sapling",
                      jungle = "jungle_sapling", acacia = "acacia_sapling", dark_oak = "dark_oak_sapling"}) do
    B.isSapling[B.byName[n].id] = true
    B.sapling[B.byName[n].id] = kind
end

for _, it in ipairs(items) do
    it.isBlock = false
    it.stack = it.stack or (it.tool and 1 or 64)
    -- Как держится и что делает ПКМ (Item.isFull3D, getItemUseAction).
    it.full3d = it.tool ~= nil or it.name == "stick" or it.name == "carrot_on_a_stick"
    if it.food then it.use = "eat"
    elseif it.drink then it.use = "drink"
    elseif it.tool == "sword" then it.use = "block"
    elseif it.bow then it.use = "bow" end
    B.byId[it.id] = it
    B.byName[it.name] = it
    B.itemList[#B.itemList + 1] = it
end

-- Что выпадает: имя предмета/блока или "none". По умолчанию — сам блок.
-- Сколько выпадает (count = {от, до}) и сколько опыта (xp — число или {от, до}).
local function roll(v)
    if type(v) == "table" then return v[1] + math.random(0, v[2] - v[1]) end
    return v or 0
end
function B.dropCount(id)
    local d = B.byId[id]
    return d and d.count and roll(d.count) or 1
end
function B.xpOf(id)
    local d = B.byId[id]
    return d and roll(d.xp) or 0
end

function B.dropOf(id)
    local d = B.byId[id]
    if not d then return nil end
    if d.drop == "none" then return nil end
    if d.drop then return B.byName[d.drop].id end
    return id
end

-- Имена текстур граней. "!" в конце имени — плитку красит цвет растительности
-- (серые в паке трава и листва окрашиваются при сборке атласа).
function B.faceNames(d)
    local side = d.side or d.tex
    return {
        top = d.top or d.tex,
        bottom = d.bottom or d.top or d.tex,
        side = side,
        front = d.front or side,
    }
end

-- Блоки с лицевой стороной (печь, тыква): сторона оригинала 0..5 (низ,
-- верх, −Z, +Z, −X, +X), на которой лицо при метаданных meta. Печь
-- (BlockFurnace.getIcon) — лицо на стороне meta (2..5); старая печь без
-- метаданных — как 3 (+Z, как рисовалась раньше). Тыква (BlockPumpkin) — 0 → +Z,
-- 1 → −X, 2 → −Z, 3 → +X.
local PUMPKIN_FRONT = {[0] = 3, [1] = 4, [2] = 2, [3] = 5}
function B.frontSide(id, meta)
    local d = B.byId[id]
    if not d or not d.facing then return nil end
    if d.facing == "furnace" then
        if meta < 2 or meta > 5 then return 3 end
        return meta
    end
    return PUMPKIN_FRONT[meta & 3]
end

-- Метаданные лица к игроку при постановке (onBlockPlacedBy): yaw — наш
-- поворот (0 — смотрит в −Z), у оригинала rotationYaw = 180 − yaw.
-- Печь: floor(rotationYaw·4/360 + 0.5) & 3 → 2, 5, 3, 4; тыква:
-- floor(rotationYaw·4/360 + 2.5) & 3.
local FURNACE_META = {[0] = 2, [1] = 5, [2] = 3, [3] = 4}
function B.placeMeta(id, yaw)
    local d = B.byId[id]
    if not d or not d.facing then return nil end
    local mc = 180 - yaw
    if d.facing == "furnace" then return FURNACE_META[math.floor(mc * 4 / 360 + 0.5) & 3] end
    return math.floor(mc * 4 / 360 + 2.5) & 3
end

-- Самопроверка (--gencheck, строка FACINGCHECK): печь лицом к игроку при
-- любом из четырёх направлений взгляда; тыква — по своей таблице.
function B.facingSelfCheck()
    local f = B.byName.furnace.id
    -- Игрок смотрит на −Z (yaw 0) — лицо на +Z (сторона 3) и т. д.
    local want = {[0] = 3, [90] = 5, [180] = 2, [-90] = 4}
    local ok = true
    for yaw, side in pairs(want) do
        if B.frontSide(f, B.placeMeta(f, yaw)) ~= side then ok = false end
    end
    local p = B.byName.pumpkin.id
    local pumpkin = B.frontSide(p, B.placeMeta(p, 0)) == 3 and B.frontSide(p, B.placeMeta(p, 90)) == 5
    local legacy = B.frontSide(f, 0) == 3
    local all = ok and pumpkin and legacy
    return string.format("FACINGCHECK: %s печь=%s тыква=%s старая=%s", all and "PASS" or "FAIL", tostring(ok),
        tostring(pumpkin), tostring(legacy))
end

-- Faces use the standard block order: -Y, +Y, -Z, +Z, -X, +X.
-- An explicit bit mask overrides the full opaque block default.
-- Material solidity is separate from B.solid (voxel collision broad phase).
-- Hinged models remain wooden; a thin snow layer has non-solid material.
function B.materialIsSolid(id)
    local d=B.byId[id]
    if d and d.materialSolid~=nil then return d.materialSolid end
    return B.solid[id]==true
end

function B.supportsFixture(id,face)
    local d=B.byId[id]
    local mask=d and d.fixtureFaces
    if mask~=nil then return (mask & (1<<face))~=0 end
    return B.opaque[id] or false
end

function B.title(id)
    local d = B.byId[id]
    return d and d.title or "?"
end

function B.maxStack(id)
    local d = B.byId[id]
    return d and d.stack or 64
end

return B
