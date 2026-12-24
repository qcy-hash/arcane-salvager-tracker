local ADDON_NAME, ns = ...
ns = ns or {}

local AH = C_AuctionHouse
local DISENCHANT_SPELL = 13262
local SALVAGER_AURA_SPELL = 1283701
local BUFF_CUTOFF_SEC = 150 -- 2:30 remaining cutoff for bulk mail
local MAIL_STOP_REMAINING_SEC = 10 -- Halt mail completely with 10s left so bagged items finish DEing

local CLASS_WEAPON = 2
local CLASS_ARMOR = 4
local COSMETIC_SUBCLASS = 5
local FISHING_POLE_SUBCLASS = 20
local NO_DE_EQUIPLOC = { INVTYPE_BODY = true, INVTYPE_TABARD = true }
local MAX_VISIBLE_ROWS = 8

local MAT_IDS = {
    SOUL_DUST     = 11083,
    VISION_DUST   = 11137,
    DREAM_DUST    = 11176,
    ILLUSION_DUST = 16204,
    G_MAGIC       = 10939,
    L_MAGIC       = 10938,
    G_ASTRAL      = 11082,
    L_MYSTIC      = 11134,
    G_MYSTIC      = 11135,
    L_NETHER      = 11174,
    G_NETHER      = 11175,
    L_ETERNAL     = 16202,
    G_ETERNAL     = 16203,
    LG_GLIMMERING = 11084,
    SM_GLOWING    = 11138,
    LG_GLOWING    = 11139,
    SM_RADIANT    = 11177,
    LG_RADIANT    = 11178,
    SM_BRILLIANT  = 14343,
    LG_BRILLIANT  = 14344,
}

-- Uncommon armor & weapon disenchant yields (ilvl 26-65) for WoW Forever
local DE_BRACKETS = {
    { minIlvl = 26, maxIlvl = 30, dust = { MAT_IDS.SOUL_DUST,     1, 2 }, ess = { MAT_IDS.G_ASTRAL,  1, 2 }, wEss = { MAT_IDS.G_MAGIC, 1, 2 }, shd = MAT_IDS.LG_GLIMMERING, odds = { 75,   20, 5   }, wOdds = { 20,   75, 5   } },
    { minIlvl = 31, maxIlvl = 35, dust = { MAT_IDS.SOUL_DUST,     2, 5 }, ess = { MAT_IDS.L_MYSTIC,  1, 2 },                              shd = MAT_IDS.SM_GLOWING,    odds = { 75,   20, 5   }, wOdds = { 20,   75, 5   } },
    { minIlvl = 36, maxIlvl = 40, dust = { MAT_IDS.VISION_DUST,   1, 2 }, ess = { MAT_IDS.G_MYSTIC,  1, 2 },                              shd = MAT_IDS.LG_GLOWING,    odds = { 75,   20, 5   }, wOdds = { 20,   75, 5   } },
    { minIlvl = 41, maxIlvl = 45, dust = { MAT_IDS.VISION_DUST,   2, 5 }, ess = { MAT_IDS.L_NETHER,  1, 2 },                              shd = MAT_IDS.SM_RADIANT,    odds = { 75,   20, 5   }, wOdds = { 20,   75, 5   } },
    { minIlvl = 46, maxIlvl = 50, dust = { MAT_IDS.DREAM_DUST,    1, 2 }, ess = { MAT_IDS.G_NETHER,  1, 2 },                              shd = MAT_IDS.LG_RADIANT,    odds = { 75,   20, 5   }, wOdds = { 20,   75, 5   } },
    { minIlvl = 51, maxIlvl = 55, dust = { MAT_IDS.DREAM_DUST,    2, 5 }, ess = { MAT_IDS.L_ETERNAL, 1, 2 },                              shd = MAT_IDS.SM_BRILLIANT,  odds = { 75,   20, 5   }, wOdds = { 22,   75, 3   } },
    { minIlvl = 56, maxIlvl = 60, dust = { MAT_IDS.ILLUSION_DUST, 1, 2 }, ess = { MAT_IDS.G_ETERNAL, 1, 2 },                              shd = MAT_IDS.LG_BRILLIANT,  odds = { 77.5, 20, 2.5 }, wOdds = { 22.5, 75, 2.5 } },
    { minIlvl = 61, maxIlvl = 65, dust = { MAT_IDS.ILLUSION_DUST, 2, 5 }, ess = { MAT_IDS.G_ETERNAL, 2, 3 },                              shd = MAT_IDS.LG_BRILLIANT,  odds = { 77.5, 20, 2.5 }, wOdds = { 22.5, 75, 2.5 } },
}

local deState = {
    queue = {},
    doomed = {},
    noDE = {},
    casting = false,
    castStartedAt = 0,
    lastClick = nil,
    armed = nil,
    preferredGuid = nil,
    scrollOffset = 0,
    bindingActive = false,
    hoverAccum = 0,
    fighting = false,
    bagFull = {
        mode = nil,
        dismissed = false,
        dismissedFreeSlots = nil,
        invFullActive = false,
        invFullFreeSlots = 0,
        invFullQueueCount = 0,
        lastSoundAt = -999,
        lastRaidWarnAt = -999,
        freeSlots = 0,
        keepFree = 3,
        waiting = 0,
        stripShown = false,
        pendingStripSync = false,
    },
}

local mailState = {
    open = false,
    running = false,
    windDown = false,
    windDownAlerted = false,
    windDownStopped = false,
    buffExpiredStopped = false,
    lastWindDownSec = nil,
    pausedFull = false,
    waitingUpdate = false,
    inFlightUntil = 0,
    lastLootAt = 0,
    sawInboxUpdate = false,
    lootedCount = 0,
    skippedCount = 0,
    skippedSigs = {},
    inFlight = nil,
    timer = nil,
    statusNote = nil,
    pendingAutoOpen = false,
}

local ui = {
    rows = {},
    neverRows = {},
}

------------------------------------------------------------
-- 1. Safe Helpers & DB Initialization
------------------------------------------------------------
local function EnsureDEDB()
    SalvagerTrackerDB = SalvagerTrackerDB or {}
    if type(SalvagerTrackerDB.deNeverList) ~= "table" then
        SalvagerTrackerDB.deNeverList = {}
    end
    if type(SalvagerTrackerDB.noDE) ~= "table" then
        SalvagerTrackerDB.noDE = {}
    end
    if SalvagerTrackerDB.deRequireBuff == nil then
        SalvagerTrackerDB.deRequireBuff = true
    end
    if SalvagerTrackerDB.deScrollToDE == nil then
        SalvagerTrackerDB.deScrollToDE = true
    end
    if type(SalvagerTrackerDB.deKeepFreeSlots) ~= "number" then
        SalvagerTrackerDB.deKeepFreeSlots = 3
    end
    SalvagerTrackerDB.deKeepFreeSlots = math.max(0, math.min(20, math.floor(SalvagerTrackerDB.deKeepFreeSlots + 0.5)))
end

-- Built-in un-disenchantable armor/weapon itemIDs (includes 249234 Dreambough Wand)
local BUILTIN_NO_DE = {}
do
    local function addIDs(ids)
        for i = 1, #ids do
            BUILTIN_NO_DE[ids[i]] = true
        end
    end
    -- Forever client un-disenchantable items
    addIDs({
        4614, 11287, 11288, 11289, 12185, 12584, 15200, 16315, 16335, 16336, 16337, 16341, 16342, 16345,
        16367, 16369, 16370, 16391, 16392, 16393, 16394, 16395, 16396, 16397, 16398, 16399, 16400, 16401,
        16402, 16403, 16404, 16405, 16406, 16407, 16409, 16410, 16411, 16412, 16413, 16414, 16415, 16416,
        16417, 16418, 16419, 16420, 16421, 16422, 16423, 16424, 16425, 16426, 16427, 16428, 16429, 16430,
        16431, 16432, 16433, 16434, 16435, 16436, 16437, 16438, 16439, 16440, 16441, 16442, 16443, 16444,
        16445, 16446, 16447, 16448, 16449, 16450, 16451, 16452, 16453, 16454, 16455, 16456, 16457, 16458,
        16459, 16460, 16461, 16462, 16463, 16464, 16465, 16466, 16467, 16468, 16469, 16470, 16471, 16472,
        16473, 16474, 16475, 16476, 16477, 16478, 16479, 16480, 16481, 16482, 16483, 16484, 16485, 16486,
        16487, 16488, 16489, 16490, 16491, 16492, 16493, 16494, 16495, 16496, 16497, 16498, 16499, 16500,
        16501, 16502, 16503, 16504, 16505, 16506, 16507, 16508, 16509, 16510, 16511, 16512, 16513, 16514,
        16515, 16516, 16517, 16518, 16519, 16520, 16521, 16522, 16523, 16524, 16525, 16527, 16528, 16529,
        16530, 16531, 16532, 16533, 16534, 16535, 16536, 16537, 16538, 16539, 16540, 16541, 16542, 16543,
        16544, 16545, 16546, 16547, 16548, 16549, 16550, 16551, 16552, 16553, 16554, 16555, 16556, 16557,
        16558, 16559, 16560, 16561, 16562, 16563, 16564, 16565, 16566, 16567, 16568, 16569, 16570, 16571,
        16572, 16573, 16574, 16575, 16576, 16577, 16578, 16579, 16580, 17562, 17563, 17564, 17565, 17566,
        17567, 17568, 17569, 17570, 17571, 17572, 17573, 17574, 17575, 17576, 17577, 17578, 17579, 17580,
        17581, 17582, 17583, 17584, 17585, 17586, 17587, 17588, 17589, 17590, 17591, 17592, 17593, 17594,
        17595, 17596, 17597, 17598, 17599, 17600, 17601, 17602, 17603, 17604, 17605, 17606, 17607, 17608,
        17609, 17610, 17611, 17612, 17613, 17614, 17615, 17616, 17617, 17618, 17619, 17620, 17621, 17622,
        17623, 17624, 17625, 17690, 17691, 17900, 17901, 17902, 17903, 17904, 17905, 17906, 17907, 17908,
        17909, 18427, 18428, 18429, 18430, 18432, 18434, 18435, 18436, 18437, 18440, 18441, 18442, 18443,
        18444, 18445, 18447, 18448, 18449, 18452, 18453, 18454, 18455, 18456, 18457, 18461, 18713, 18715,
        18747, 18825, 18826, 18827, 18828, 18830, 18831, 18833, 18834, 18835, 18836, 18837, 18838, 18840,
        18843, 18844, 18845, 18846, 18847, 18848, 18849, 18850, 18851, 18852, 18853, 18854, 18855, 18856,
        18857, 18858, 18859, 18860, 18862, 18863, 18864, 18865, 18866, 18867, 18868, 18869, 18871, 18873,
        18874, 18876, 18877, 19083, 19084, 19085, 19086, 19087, 19088, 19089, 19090, 19091, 19092, 19093,
        19094, 19095, 19096, 19097, 19098, 19099, 19100, 19101, 19102, 19103, 19104, 19308, 19309, 19310,
        19311, 19312, 19315, 19321, 19323, 19324, 19325, 19510, 19511, 19512, 19513, 19514, 19515, 19516,
        19517, 19518, 19519, 19520, 19521, 19522, 19523, 19524, 19525, 19526, 19527, 19528, 19529, 19530,
        19531, 19532, 19533, 19534, 19535, 19536, 19537, 19538, 19539, 19540, 19541, 19542, 19543, 19544,
        19545, 19546, 19547, 19548, 19549, 19550, 19551, 19552, 19553, 19554, 19555, 19556, 19557, 19558,
        19559, 19560, 19561, 19562, 19563, 19564, 19565, 19566, 19567, 19568, 19569, 19570, 19571, 19572,
        19573, 19574, 19575, 19576, 19577, 19578, 19579, 19580, 19581, 19582, 19583, 19584, 19585, 19586,
        19587, 19588, 19589, 19590, 19591, 19592, 19593, 19594, 19595, 19596, 19597, 19598, 19599, 19600,
        19601, 19602, 19603, 19604, 19605, 19606, 19607, 19608, 19609, 19610, 19611, 19612, 19613, 19614,
        19615, 19616, 19617, 19618, 19619, 19620, 19621, 19822, 19823, 19824, 19825, 19826, 19827, 19828,
        19829, 19830, 19831, 19832, 19833, 19834, 19835, 19836, 19838, 19839, 19840, 19841, 19842, 19843,
        19844, 19845, 19846, 19847, 19848, 19849, 19972, 20033, 20034, 20041, 20042, 20043, 20044, 20045,
        20046, 20047, 20048, 20049, 20050, 20051, 20052, 20053, 20054, 20055, 20056, 20057, 20058, 20059,
        20060, 20061, 20068, 20069, 20070, 20071, 20072, 20073, 20088, 20089, 20090, 20091, 20092, 20093,
        20094, 20095, 20096, 20097, 20098, 20099, 20100, 20101, 20102, 20103, 20104, 20105, 20106, 20107,
        20108, 20109, 20110, 20111, 20112, 20113, 20114, 20115, 20116, 20117, 20118, 20119, 20120, 20121,
        20122, 20123, 20124, 20125, 20126, 20127, 20128, 20129, 20145, 20150, 20151, 20152, 20153, 20154,
        20155, 20156, 20157, 20158, 20159, 20160, 20161, 20162, 20163, 20164, 20165, 20166, 20167, 20168,
        20169, 20170, 20171, 20172, 20173, 20174, 20175, 20176, 20177, 20178, 20179, 20180, 20181, 20182,
        20183, 20184, 20185, 20186, 20187, 20188, 20189, 20190, 20191, 20192, 20193, 20194, 20195, 20196,
        20197, 20198, 20199, 20200, 20201, 20202, 20203, 20204, 20205, 20206, 20207, 20208, 20209, 20210,
        20211, 20212, 20214, 20220, 20241, 20283, 20406, 20407, 20408, 20425, 20426, 20427, 20428, 20429,
        20430, 20431, 20434, 20437, 20438, 20439, 20440, 20441, 20442, 20443, 20444, 20487, 20488, 21115,
        21116, 21117, 21118, 21119, 21120, 21189, 21190, 21196, 21197, 21198, 21199, 21200, 21201, 21202,
        21203, 21204, 21205, 21206, 21207, 21208, 21209, 21210, 21326, 21392, 21393, 21394, 21395, 21396,
        21397, 21398, 21399, 21400, 21401, 21402, 21403, 21404, 21405, 21406, 21407, 21408, 21409, 21410,
        21411, 21412, 21413, 21414, 21415, 21416, 21417, 21418, 21563, 21565, 21566, 21567, 21568, 22651,
        22672, 22673, 22676, 22740, 22741, 22742, 22743, 22744, 22745, 22747, 22748, 22749, 22750, 22752,
        22753, 22843, 22852, 22855, 22856, 22857, 22858, 22859, 22860, 22862, 22863, 22864, 22865, 22867,
        22868, 22869, 22870, 22872, 22873, 22874, 22875, 22876, 22877, 22878, 22879, 22880, 22881, 22882,
        22883, 22884, 22885, 22886, 22887, 23206, 23207, 23243, 23244, 23251, 23252, 23253, 23254, 23255,
        23256, 23257, 23258, 23259, 23260, 23261, 23262, 23263, 23264, 23272, 23273, 23274, 23275, 23276,
        23277, 23278, 23279, 23280, 23281, 23282, 23283, 23284, 23285, 23286, 23287, 23288, 23289, 23290,
        23291, 23292, 23293, 23294, 23295, 23296, 23297, 23298, 23299, 23300, 23301, 23302, 23303, 23304,
        23305, 23306, 23307, 23308, 23309, 23310, 23311, 23312, 23313, 23314, 23315, 23316, 23317, 23318,
        23319, 23451, 23452, 23453, 23454, 23455, 23456, 23464, 23465, 23466, 23467, 23468, 23469, 23558,
        23570, 44803, 49715, 205420, 206381, 206382, 206386, 206387, 206388, 206954, 208414, 208689, 208849,
        208851, 209611, 209612, 209613, 209614, 209615, 209616, 209617, 209618, 209619, 209620, 209621,
        209622, 209623, 209624, 209625, 209626, 210195, 210534, 211472, 217287, 219345, 220915, 221344,
        225838, 227444, 234819, 235044, 249144, 249232, 249234, 249237, 249385, 266151, 266152, 268484,
        268873, 270084, 271720, 271903, 271904, 271905, 271906, 271908, 271909, 271910, 271911, 271913,
        271914, 271915, 271916, 271917, 271918, 271919, 271920, 271940, 271941, 271945, 271946, 271955,
        272059, 272060, 272061, 272062, 272064, 272065, 272066, 272067, 272068, 272069, 272070, 272071,
        272072, 272073, 272074, 272075, 272095, 272096, 272097, 272098, 272105, 272451, 272452, 272453,
        272454, 272455, 272456, 272457, 272458, 272459, 272461, 272462, 272463, 272464, 272465, 272467,
        272468, 272469, 272470, 272471, 272472, 272473, 272474, 272475, 272476, 272477, 272478, 272479,
        272480, 272481, 272483, 272484, 272485, 272486, 272487, 272488, 272489, 272490, 272492, 272494,
        272495, 272496, 272497, 272498, 272499, 272500, 272501, 272502, 272503, 272504, 272505, 272506,
        272507, 272508, 272509, 272510, 272511, 272512, 272513, 272514, 272515, 272516, 272517, 272518,
        272519, 272520, 272521, 272522, 272523, 272524, 272525, 272526, 272527, 272528, 272529, 272530,
        272531, 272532, 272533, 272534, 272535, 272536, 272537, 272538, 272539, 272540, 272541, 272542,
        272543, 272544, 272545, 272548, 272549, 272550, 272551, 272552, 272553, 272554, 272555, 272556,
        272557, 272558, 272559, 272560, 272561, 272562, 272563, 272564, 272565, 272566, 272567, 272568,
        272569, 272570, 272571, 272572, 272573, 272574, 272575, 272576, 272577, 272578, 272579, 272580,
        272581, 272582, 272589, 272591, 272592, 272593, 272594, 272595, 272596, 272597, 272598, 272599,
        272600, 272601, 272602, 272603, 272604, 272606, 272608, 272609, 272611, 272614, 272617, 272619,
        272625, 272626, 272627, 272630, 272634, 272636, 272637, 272640, 272641, 272642, 272643, 272647,
        272648, 272649, 272650, 272656, 272657, 272663, 272669, 272670, 272671, 272677, 272678, 272680,
        272681, 272682, 272683, 272684, 272685, 272686, 272693, 272698, 272699, 272700, 272701, 272702,
        272703, 272704, 272705, 272706, 272707, 272708, 272709, 272710, 272711, 272712, 272713, 272715,
        272716, 272717, 272718, 272719, 272720, 272721, 272722, 272723, 272724, 272725, 272726, 272727,
        272728, 272729, 272730, 272731, 272732, 272733, 272734, 272735, 272736, 272737, 272738, 272739,
        272740, 272741, 272742, 272743, 272744, 272745, 272746, 272747, 272748, 272749, 272750, 272751,
        272752, 272753, 272754, 272755, 272756, 272757, 272758, 272759, 272760, 272761, 272762, 272763,
        272764, 272765, 272766, 272767, 272768, 272769, 272770, 272771, 272772, 272773, 272774, 272775,
        272776, 272777, 272778, 272779, 272780, 272781, 272782, 272783, 272784, 272785, 272786, 272787,
        272788, 272789, 272790, 272791, 272792, 272793, 272794, 272795, 272796, 272797, 272800, 272801,
        272802, 272803, 272804, 272805, 272806, 272807, 272808, 272809, 272810, 272811, 272812, 272813,
        272814, 272815, 272816, 272817, 272818, 272819, 272820, 272821, 272822, 272823, 272824, 272825,
        272828, 272830, 272834, 272835, 272838, 272839, 272840, 272841, 272842, 272843, 272844, 272845,
        272846, 272847, 272848, 272849, 272850, 272851, 272852, 272853, 272854, 272855, 272856, 272857,
        272858, 272859, 273324, 273325, 273327, 273328, 273329, 273330, 273331, 273332, 273333, 273334,
        273336, 273337, 273338, 273339, 273340, 273341, 273342, 273343, 273344, 273345, 273346, 273347,
        273348, 273349, 273350, 273351, 273352, 273353, 273355, 273356, 273357, 273358, 273359, 273360,
        273361, 273362, 273363, 273364, 273365, 273366, 273367, 273368, 273369, 273370, 273371, 273372,
        273373, 273374, 273375, 273377, 273378, 273379, 273380, 273381, 273382, 273383, 273384, 273385,
        273386, 273387, 273388, 273389, 273390, 273391, 273392, 273393, 273394, 273395, 273396, 273397,
        273398, 273399, 273400, 273401, 273402, 273403, 273404, 273405, 273406, 273407, 273408, 273409,
        273410, 273411, 273412, 273413, 273414, 273415, 273416, 273417, 273418, 273419, 273420, 273421,
        273422, 273423, 273424, 273425, 273426, 273427, 273428, 273429, 273430, 273431, 273432, 273433,
        273434, 273435, 273436, 273443, 273444, 273445, 273447, 273448, 273449, 273450, 274021, 274022,
        274023, 274024, 274027, 274176, 274177, 274178, 274179, 274180, 274181, 274182, 274183, 274184,
        274185, 274186, 274187, 274188, 274189, 274190, 274192, 274193, 274194, 274195, 274196, 274197,
        274198, 274199, 274200, 274201, 274202, 274203, 274204, 274205, 274206, 274207, 274208, 274209,
        274210, 274211, 274212, 274213, 274214, 274215, 274217, 274218, 274219, 274220, 274221, 274222,
        274223, 274224, 274225, 274226, 274227, 274228, 274229, 274230, 274231, 274232, 274233, 274234,
        274235, 274236, 274237, 274238, 274239, 274240, 274241, 274244, 274245, 274246, 274247, 274248,
        274249, 274250, 274251, 274252, 274253, 274254, 274255, 274256, 274257, 274258, 274259, 274417,
        274418, 274419, 274420, 274444, 274445, 274740, 274741, 274742, 274743, 274744, 274745, 274746,
        274747, 274748, 274749, 274750, 274751, 274752, 274753, 274754, 274755, 274756, 274757, 274758,
        274759, 274760, 274761, 274968, 274969, 275229, 275238, 275239, 275240, 275241, 275242, 275243,
        275244, 275437, 275968, 275969, 275970, 275971, 275972, 275973, 275974, 275975, 275976, 275977,
        275979, 275980, 275981, 275982, 275983, 275984, 276199, 276200, 276201, 276202, 276203, 276204,
        276274, 278157, 278158, 278468, 278469, 281685, 281686, 281687, 281688, 281689, 281690, 281691,
        281692, 281693, 281694, 281695, 281696, 281697, 281698, 281699, 281700, 281701, 281702, 281703,
        281704, 281705, 281706, 281707, 281708, 281709, 281710, 281711, 281712, 281713, 281714, 281715,
        281716, 281717, 281718, 281719, 281720, 281721, 281722, 281723, 281724, 281725, 281727, 281728,
        281729, 281730, 281731, 281732, 281733, 285352, 285353, 287620, 287621, 287622, 287623, 287624,
        287625, 287626, 287627, 287628, 287648, 289303,
    })
    -- Classic-only un-disenchantable items
    addIDs({
        5387, 11290, 13209, 16526, 18348, 18438, 19812, 208196, 208484, 209420, 210696, 211500, 211856,
        211857, 212580, 212581, 212582, 212583, 212584, 212585, 212586, 212587, 212588, 212589, 212590,
        213087, 213088, 215371, 216495, 216496, 216497, 216498, 216499, 216500, 216501, 216502, 216503,
        216504, 216505, 216506, 216507, 216508, 216509, 216510, 216511, 216512, 216513, 216516, 216517,
        216518, 216519, 216520, 216521, 216522, 216607, 216615, 216620, 216621, 216622, 216623, 216698,
        216699, 216700, 216701, 216702, 216703, 216704, 216705, 216706, 216707, 216884, 216938, 216939,
        216941, 219022, 219023, 219024, 219135, 219136, 219137, 219223, 219326, 219343, 220173, 220536,
        220621, 220649, 220794, 220795, 220796, 220797, 220798, 220799, 220800, 220801, 220803, 220804,
        220806, 220807, 220808, 220809, 220810, 220811, 220812, 220813, 220814, 220815, 220816, 220817,
        220818, 220819, 220820, 220821, 220822, 220823, 220824, 220825, 220826, 220827, 220828, 220829,
        220830, 220831, 220832, 220833, 220834, 220835, 220836, 220837, 220838, 220839, 220840, 220841,
        220842, 220843, 220844, 220845, 220846, 220847, 220848, 220849, 220850, 220851, 220852, 220853,
        220854, 220855, 220856, 220857, 220858, 220859, 220860, 220861, 220862, 220863, 220864, 220865,
        220866, 220867, 220868, 220869, 220870, 220871, 220872, 220873, 220874, 220875, 220876, 220877,
        220878, 220879, 220880, 220881, 220882, 220883, 220884, 220885, 220886, 220887, 220888, 220889,
        220890, 220891, 220892, 220893, 220894, 220895, 220896, 220897, 220898, 220899, 220900, 220901,
        220902, 220903, 220904, 220905, 220906, 220907, 220908, 220909, 221193, 221369, 221374, 221376,
        221377, 221378, 221379, 221380, 221381, 221382, 221383, 221384, 221385, 221386, 221387, 221388,
        221389, 221390, 221391, 221392, 221393, 221394, 221395, 221396, 221397, 221398, 221399, 221400,
        221401, 221402, 221403, 221404, 221405, 221406, 221407, 221408, 221409, 221410, 221411, 221412,
        221413, 221414, 221415, 221416, 221417, 221419, 221420, 221421, 221422, 221423, 221424, 221425,
        221426, 221427, 221429, 221430, 221431, 221432, 221434, 221435, 221436, 221437, 221438, 221439,
        221440, 221441, 221442, 221443, 221446, 221447, 221448, 221450, 221451, 221452, 221453, 221454,
        221455, 221456, 221457, 221458, 221459, 221460, 221462, 221463, 221464, 221465, 221466, 221467,
        221468, 221469, 223073, 223074, 223075, 223076, 223077, 223078, 223164, 223167, 223169, 223172,
        223186, 223192, 223193, 223194, 223195, 223196, 223197, 224004, 224005, 224006, 224281, 224282,
        225893, 227042, 227043, 227044, 227045, 227046, 227047, 227048, 227049, 227050, 227051, 227052,
        227053, 227054, 227055, 227056, 227057, 227058, 227059, 227060, 227061, 227062, 227063, 227064,
        227065, 227066, 227067, 227068, 227069, 227070, 227071, 227072, 227073, 227074, 227075, 227076,
        227077, 227078, 227079, 227080, 227081, 227082, 227083, 227084, 227085, 227086, 227087, 227088,
        227089, 227090, 227091, 227092, 227093, 227094, 227095, 227096, 227097, 227098, 227099, 227100,
        227101, 227102, 227103, 227104, 227105, 227106, 227107, 227108, 227109, 227110, 227111, 227112,
        227113, 227114, 227115, 227116, 227117, 227118, 227119, 227120, 227121, 227122, 227123, 227124,
        227125, 227126, 227127, 227128, 227129, 227130, 227131, 227132, 227133, 227134, 227135, 227136,
        227137, 227138, 227139, 227140, 227141, 227142, 227143, 227144, 227145, 227146, 227147, 227148,
        227149, 227150, 227151, 227152, 227153, 227154, 227155, 227156, 227157, 227158, 227159, 227160,
        227161, 227162, 227163, 227164, 227165, 227166, 227167, 227168, 227169, 227170, 227171, 227172,
        227173, 227174, 227175, 227176, 227177, 227178, 227179, 227180, 227181, 227182, 227183, 227184,
        227185, 227186, 227187, 227188, 227189, 227190, 227191, 227192, 227193, 227194, 227195, 227196,
        227197, 227198, 227199, 227200, 227201, 227202, 227203, 227204, 227205, 227206, 227207, 227915,
        227923, 228172, 228184, 228332, 228334, 228410, 228432, 228498, 228679, 230002, 231316, 231317,
        231318, 231319, 231320, 231321, 231322, 231323, 231324, 231325, 231326, 231327, 231328, 231329,
        231330, 231331, 231332, 231333, 231334, 231335, 231336, 231337, 231338, 231339, 231340, 231341,
        231342, 231343, 231346, 231347, 231348, 231349, 231350, 231351, 231352, 231353, 231530, 231531,
        231532, 231533, 231534, 231535, 231536, 231537, 231538, 231539, 231540, 231541, 231543, 231544,
        231545, 231546, 231547, 231548, 231549, 231551, 231552, 231553, 231554, 231555, 231557, 231558,
        231560, 231561, 231562, 231563, 231564, 231565, 231566, 231567, 231568, 231569, 231570, 231571,
        231572, 231573, 231574, 231575, 231576, 231577, 231578, 231579, 231580, 231581, 231582, 231583,
        231584, 231585, 231586, 231587, 231588, 231589, 231590, 231591, 231592, 231593, 231594, 231595,
        231596, 231597, 231598, 231599, 231600, 231601, 231602, 231603, 231604, 231605, 231606, 231607,
        231608, 231609, 231610, 231611, 231612, 231613, 231614, 231615, 231616, 231617, 231618, 231619,
        231620, 231621, 231622, 231623, 231624, 231626, 231627, 231628, 231630, 231631, 231632, 231633,
        231634, 231635, 231639, 231640, 231641, 231643, 231645, 231646, 231647, 231648, 231649, 231650,
        231651, 231652, 231653, 231654, 231655, 231656, 231657, 231658, 231659, 231660, 231661, 231662,
        231663, 231664, 231665, 231666, 231667, 231668, 231669, 231670, 231671, 231672, 231673, 231674,
        231675, 231676, 231677, 231678, 231679, 231680, 231681, 231682, 231683, 231684, 231685, 231686,
        231687, 231688, 231689, 231690, 231691, 231692, 231693, 231694, 231695, 231696, 231697, 231698,
        231699, 231700, 231701, 231702, 231703, 231704, 231705, 231706, 233417, 233418, 233419, 233420,
        233421, 233422, 233423, 233424, 233425, 233426, 233427, 233428, 233429, 233430, 233431, 233432,
        233433, 233434, 233435, 233436, 233437, 233438, 233439, 233440, 233441, 233442, 233443, 233627,
        233628, 233724, 233725, 233726, 233727, 233728, 233741, 233742, 233743, 233744, 233745, 233746,
        233747, 233748, 233749, 233750, 233751, 233752, 233753, 233754, 233755, 233756, 233757, 233758,
        233759, 233760, 233761, 233762, 233763, 233764, 233765, 233766, 233767, 233768, 233769, 233770,
        233771, 233772, 233773, 233774, 233775, 233776, 233777, 233778, 233779, 233780, 233781, 233782,
        233783, 233784, 233785, 233786, 233787, 233788, 233789, 233790, 234016, 234017, 234018, 234019,
        234020, 234021, 234022, 234023, 234024, 234025, 234026, 234027, 234028, 234029, 234030, 234031,
        234032, 234033, 234034, 234035, 234198, 234199, 234200, 234201, 234202, 234436, 234437, 234438,
        234439, 234440, 234463, 234542, 234543, 234545, 234546, 234547, 234548, 234549, 234550, 234551,
        234552, 234553, 234554, 234555, 234556, 234557, 234558, 234559, 234560, 234561, 234562, 234563,
        234564, 234565, 234566, 234567, 234568, 234569, 234570, 234571, 234574, 234576, 234578, 234579,
        234580, 234581, 234582, 234583, 234584, 234585, 234586, 234587, 234588, 234589, 234590, 234614,
        234761, 234964, 234965, 234966, 234967, 234968, 235005, 235006, 235007, 235008, 235009, 235010,
        235011, 235012, 235013, 235473, 235474, 235476, 235477, 235478, 235479, 235480, 235481, 236351,
        236352, 237278, 237279, 237280, 237281, 237282, 237283, 237285, 237286, 237287, 237288, 237289,
        237814, 237815, 237817, 237818, 237819, 237820, 237821, 237822, 237823, 237824, 237825, 237826,
        242314, 242315, 242316, 242317,
    })
end

function ns.IsUnDisenchantable(itemID)
    local id = tonumber(itemID)
    if not id then return false end
    if BUILTIN_NO_DE[id] then return true end
    if deState.noDE[id] then return true end
    if SalvagerTrackerDB and type(SalvagerTrackerDB.noDE) == "table" and SalvagerTrackerDB.noDE[id] then
        return true
    end
    return false
end

local function IsSecret(val)
    return issecretvalue and issecretvalue(val) or false
end

local function InCombat()
    return deState.fighting or (InCombatLockdown and InCombatLockdown()) or false
end

local function SafeFormatMoney(copper)
    if ns and ns.FormatMoney then
        return ns.FormatMoney(copper)
    end
    copper = math.floor(math.abs(copper or 0) + 0.5)
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    local str = ""
    if g > 0 then str = str .. g .. "|cffffd700g|r " end
    if g > 0 or s > 0 then str = str .. s .. "|cffc7c7cfs|r " end
    str = str .. c .. "|cffeda55fc|r"
    return str
end

local function SafePlayAlert()
    if ns and ns.PlayAlertSound then
        ns.PlayAlertSound()
    elseif PlaySound then
        local sid = (SOUNDKIT and SOUNDKIT.READY_CHECK) or 8960
        local ok = pcall(PlaySound, sid, "Master")
        if not ok then pcall(PlaySound, sid) end
    end
end

local function SafeGetMatPrice(itemID)
    local p = (ns and ns.GetMaterialPrice and ns.GetMaterialPrice(itemID)) or 0
    if (not p or p == 0) and itemID == MAT_IDS.G_MAGIC and ns and ns.GetMaterialPrice then
        local lesser = ns.GetMaterialPrice(MAT_IDS.L_MAGIC)
        if lesser and lesser > 0 then
            p = lesser * 3
        end
    end
    return p or 0
end

function deState.IsBatchSessionActive()
    return (ns and ns.IsBatchSessionActive and ns.IsBatchSessionActive()) and true or false
end

local function SafeHasSalvagerBuff(forceCheck)
    if not forceCheck and not deState.IsBatchSessionActive() then
        return false, false
    end
    if ns and ns.HasSalvagerBuff then
        return ns.HasSalvagerBuff(forceCheck)
    end
    if C_Secrets and C_Secrets.ShouldAurasBeSecret then
        local okSec, sec = pcall(C_Secrets.ShouldAurasBeSecret)
        if okSec and sec then
            return false, true
        end
    end
    if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, SALVAGER_AURA_SPELL)
        if not ok then
            return false, true
        end
        if aura ~= nil then
            if IsSecret(aura) then
                return false, true
            end
            if type(aura) == "table" then
                if IsSecret(aura.spellId) then
                    return false, true
                end
                if aura.spellId == SALVAGER_AURA_SPELL then
                    return true, false
                end
            end
        end
    end
    local sawSecret = false
    for i = 1, 200 do
        local name, spellId
        if C_UnitAuras and C_UnitAuras.GetBuffDataByIndex then
            local ok, aura = pcall(C_UnitAuras.GetBuffDataByIndex, "player", i)
            if not ok then
                return false, true
            end
            if not aura then break end
            if IsSecret(aura) then
                sawSecret = true
                break
            end
            if type(aura) == "table" then
                name = aura.name
                spellId = aura.spellId
            end
        elseif UnitBuff then
            local ok, n = pcall(UnitBuff, "player", i)
            if not ok then
                return false, true
            end
            if not n then break end
            name = n
        else
            break
        end
        if not IsSecret(spellId) and spellId == SALVAGER_AURA_SPELL then
            return true, false
        end
        if IsSecret(name) then
            sawSecret = true
        elseif type(name) == "string" then
            local lower = name:lower()
            if lower:find("boosted disenchanting", 1, true) or lower:find("arcane salvager", 1, true) then
                return true, false
            end
        end
    end
    return false, sawSecret
end

local function SafeGetSalvagerBuffRemaining(forceCheck)
    if not forceCheck and not deState.IsBatchSessionActive() then
        return nil, false
    end
    if ns and ns.GetSalvagerBuffRemaining then
        return ns.GetSalvagerBuffRemaining(forceCheck)
    end
    return nil, false
end

local function FormatClock(sec)
    sec = math.max(0, math.floor(sec or 0))
    return string.format("%02d:%02d", math.floor(sec / 60), sec % 60)
end

local function SafeGetBagNumSlots(bag)
    if C_Container and C_Container.GetContainerNumSlots then
        return C_Container.GetContainerNumSlots(bag) or 0
    elseif GetContainerNumSlots then
        return GetContainerNumSlots(bag) or 0
    end
    return 0
end

local function SafeGetBagSlotInfo(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info and info.itemID then
            return info.itemID, info.hyperlink, info.quality, info.isLocked and true or false
        end
        return nil
    elseif GetContainerItemInfo and GetContainerItemLink then
        local _, _, locked, quality, _, _, link, _, _, itemID = GetContainerItemInfo(bag, slot)
        link = link or GetContainerItemLink(bag, slot)
        local idStr = (type(link) == "string") and link:match("item:(%d+)") or nil
        itemID = itemID or (idStr and tonumber(idStr) or nil)
        if itemID then
            return itemID, link, quality, locked and true or false
        end
    end
    return nil
end

local function SafeGetSlotGUID(bag, slot, itemID, link)
    if ItemLocation and ItemLocation.CreateFromBagAndSlot and C_Item and C_Item.GetItemGUID then
        local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
        if loc and loc.IsValid and loc:IsValid() then
            local ok, guid = pcall(C_Item.GetItemGUID, loc)
            if ok and type(guid) == "string" and guid ~= "" and not IsSecret(guid) then
                return guid
            end
        end
    end
    return string.format("slot:%d:%d:%d:%s", bag, slot, itemID or 0, tostring(link or ""))
end

local function IsInEquipmentSet(bag, slot)
    if C_Container and C_Container.GetContainerItemEquipmentSetInfo then
        local ok, inSet = pcall(C_Container.GetContainerItemEquipmentSetInfo, bag, slot)
        if ok and inSet == true then
            return true
        end
    end
    return false
end

local function SafeGetItemNameAndIcon(itemID, link)
    local name, icon
    if C_Item and C_Item.GetItemInfo then
        local n, _, _, _, _, _, _, _, _, tex = C_Item.GetItemInfo(link or itemID)
        name, icon = n, tex
    elseif GetItemInfo then
        local n, _, _, _, _, _, _, _, _, tex = GetItemInfo(link or itemID)
        name, icon = n, tex
    end
    if (not name or name == "") and C_Item and C_Item.GetItemNameByID and itemID then
        name = C_Item.GetItemNameByID(itemID)
    end
    if not icon and itemID then
        if C_Item and C_Item.GetItemIconByID then
            icon = C_Item.GetItemIconByID(itemID)
        elseif GetItemIcon then
            icon = GetItemIcon(itemID)
        end
    end
    return name, icon
end

local function SafeGetItemQualityAndIlvl(itemID, link, cachedQuality)
    local quality = cachedQuality
    local ilvl
    local getInfoFn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if getInfoFn then
        local _, _, q, baseIlvl = getInfoFn(link or itemID)
        quality = quality or q
        ilvl = baseIlvl
    end
    local detailFn = (C_Item and C_Item.GetDetailedItemLevelInfo) or GetDetailedItemLevelInfo
    if detailFn and link then
        local ok, detIlvl = pcall(detailFn, link)
        if ok and type(detIlvl) == "number" and detIlvl > 0 then
            ilvl = detIlvl
        end
    end
    return quality, ilvl
end

local function GetBracketForIlvl(ilvl)
    if not ilvl or ilvl <= 0 then return nil end
    for _, b in ipairs(DE_BRACKETS) do
        if ilvl >= b.minIlvl and ilvl <= b.maxIlvl then
            return b
        end
    end
    return nil
end

local function ComputeExpectedDEValue(classID, ilvl, withSalvager)
    local b = GetBracketForIlvl(ilvl)
    if not b then return 0 end
    local isWeapon = (classID == CLASS_WEAPON)
    local odds = (isWeapon and b.wOdds) or b.odds
    local essSpec = (isWeapon and b.wEss) or b.ess

    local pDust = SafeGetMatPrice(b.dust[1])
    local pEss  = SafeGetMatPrice(essSpec[1])
    local pShd  = SafeGetMatPrice(b.shd)

    local avgDust = ((b.dust[2] + b.dust[3]) / 2) + (withSalvager and 0.5 or 0)
    local avgEss  = ((essSpec[2] + essSpec[3]) / 2) + (withSalvager and 0.5 or 0)

    local gross = ((odds[1] / 100) * avgDust * pDust)
                + ((odds[2] / 100) * avgEss * pEss)
                + ((odds[3] / 100) * pShd)

    return math.floor(gross * 0.95)
end

local function IsDisenchantableGear(itemID, link, cachedQuality)
    if not itemID then return false end
    local instantFn = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not instantFn then return false end
    local _, _, _, equipLoc, _, classID, subclassID = instantFn(itemID)
    if classID ~= CLASS_ARMOR and classID ~= CLASS_WEAPON then return false end
    if classID == CLASS_ARMOR and subclassID == COSMETIC_SUBCLASS then return false end
    if classID == CLASS_WEAPON and subclassID == FISHING_POLE_SUBCLASS then return false end
    if equipLoc and NO_DE_EQUIPLOC[equipLoc] then return false end

    local quality, ilvl = SafeGetItemQualityAndIlvl(itemID, link, cachedQuality)
    if quality ~= 2 then return false end
    if not GetBracketForIlvl(ilvl) then return false end
    return true, classID, ilvl
end

------------------------------------------------------------
-- 2. Bag Disenchant Queue Scanner
------------------------------------------------------------
local function IsDoomed(guid)
    local t = guid and deState.doomed[guid]
    if t and (GetTime() - t) < 8.0 then
        return true
    end
    if guid then deState.doomed[guid] = nil end
    return false
end

local function IsSlotSafeTarget(bag, slot, guid)
    if type(bag) ~= "number" or type(slot) ~= "number" or bag < 0 or bag > 4 or slot < 1 then
        return false
    end
    local itemID, link, quality, locked = SafeGetBagSlotInfo(bag, slot)
    if not itemID or locked then return false end
    if guid and SafeGetSlotGUID(bag, slot, itemID, link) ~= guid then return false end
    EnsureDEDB()
    if SalvagerTrackerDB.deNeverList[itemID] or ns.IsUnDisenchantable(itemID) then return false end
    if IsInEquipmentSet(bag, slot) then return false end
    local ok = IsDisenchantableGear(itemID, link, quality)
    return ok and true or false
end

local RefreshDEUI, RefreshNeverUI, RefreshMailUI, UpdateScrollBinding

local function ScanDisenchantQueue()
    EnsureDEDB()
    local q = {}
    local withSalv = SafeHasSalvagerBuff() or SalvagerTrackerDB.deRequireBuff
    for bag = 0, 4 do
        local numSlots = SafeGetBagNumSlots(bag)
        for slot = 1, numSlots do
            local itemID, link, quality, locked = SafeGetBagSlotInfo(bag, slot)
            if itemID and not locked
                and not SalvagerTrackerDB.deNeverList[itemID]
                and not ns.IsUnDisenchantable(itemID)
                and not IsInEquipmentSet(bag, slot) then
                local ok, classID, ilvl = IsDisenchantableGear(itemID, link, quality)
                if ok then
                    local guid = SafeGetSlotGUID(bag, slot, itemID, link)
                    if not IsDoomed(guid) then
                        local name, icon = SafeGetItemNameAndIcon(itemID, link)
                        local ev = ComputeExpectedDEValue(classID, ilvl, withSalv)
                        table.insert(q, {
                            guid = guid,
                            bag = bag,
                            slot = slot,
                            id = itemID,
                            link = link,
                            name = name or ("Item #" .. itemID),
                            icon = icon,
                            classID = classID,
                            ilvl = ilvl,
                            ev = ev,
                        })
                    end
                end
            end
        end
    end

    if deState.preferredGuid then
        local moved = false
        for i, entry in ipairs(q) do
            if entry.guid == deState.preferredGuid then
                if i > 1 then
                    table.insert(q, 1, table.remove(q, i))
                end
                moved = true
                break
            end
        end
        if not moved then
            deState.preferredGuid = nil
        end
    end

    deState.queue = q
    local maxOffset = math.max(0, #q - MAX_VISIBLE_ROWS)
    if deState.scrollOffset > maxOffset then
        deState.scrollOffset = maxOffset
    end
end

------------------------------------------------------------
-- 3. Secure Disenchant Button & Override Wheel Binding
------------------------------------------------------------
local function DisarmButton(btn)
    if not btn or InCombat() then return end
    btn:SetAttribute("type", nil)
    btn:SetAttribute("target-slot", nil)
    btn:SetAttribute("target-bag", nil)
    btn:SetAttribute("spell", nil)
    btn:SetAttribute("macrotext", nil)
end

local function ArmButton(btn, bag, slot)
    if not btn or InCombat() then return end
    btn:SetAttribute("type", nil)
    btn:SetAttribute("macrotext", nil)
    btn:SetAttribute("target-bag", bag)
    btn:SetAttribute("target-slot", slot)
    btn:SetAttribute("spell", DISENCHANT_SPELL)
    btn:SetAttribute("type", "spell")
end

local function IsCastBusy()
    if deState.casting then
        if (GetTime() - (deState.castStartedAt or 0)) > 5.0
            and not (UnitCastingInfo and UnitCastingInfo("player"))
            and not (UnitChannelInfo and UnitChannelInfo("player")) then
            deState.casting = false
        else
            return true
        end
    end
    if UnitCastingInfo and UnitCastingInfo("player") then return true end
    if UnitChannelInfo and UnitChannelInfo("player") then return true end
    return false
end

local function UpdateSecureDEButton()
    local btn = ui.deBtn
    if not btn then return end

    EnsureDEDB()
    local count = #deState.queue
    local casting = IsCastBusy()

    if casting then
        if not InCombat() then
            DisarmButton(btn)
        end
        deState.armed = nil
        btn:SetText("Casting...")
        btn:Disable()
        return
    end

    if InCombat() then
        btn:SetText("Wait (In Combat)")
        btn:Disable()
        return
    end

    if count == 0 then
        DisarmButton(btn)
        deState.armed = nil
        btn:SetText("Queue is empty")
        btn:Disable()
        return
    end

    if deState.IsBatchSessionActive() and SalvagerTrackerDB.deRequireBuff and not SafeHasSalvagerBuff() then
        DisarmButton(btn)
        deState.armed = nil
        btn:SetText("No Arcane Salvager buff")
        btn:Disable()
        return
    end

    local top = deState.queue[1]
    if not top or not IsSlotSafeTarget(top.bag, top.slot, top.guid) then
        ScanDisenchantQueue()
        top = deState.queue[1]
    end

    if top and IsSlotSafeTarget(top.bag, top.slot, top.guid) then
        ArmButton(btn, top.bag, top.slot)
        deState.armed = top
        btn:SetText(string.format("Disenchant (%d queued)", #deState.queue))
        btn:Enable()
    else
        DisarmButton(btn)
        deState.armed = nil
        btn:SetText("Queue is empty")
        btn:Disable()
    end
end

local bindOwner = CreateFrame("Frame", "SalvagerTrackerDEBindOwner", UIParent)

local function ClearScrollBinding()
    if not deState.bindingActive then return end
    if InCombat() then return end
    if ClearOverrideBindings then
        ClearOverrideBindings(bindOwner)
    end
    deState.bindingActive = false
end

UpdateScrollBinding = function()
    EnsureDEDB()
    local want = SalvagerTrackerDB.deScrollToDE
        and ui.frame and ui.frame:IsShown()
        and ui.frame:IsMouseOver()
        and not InCombat()
    if want then
        if not deState.bindingActive and SetOverrideBindingClick then
            SetOverrideBindingClick(bindOwner, true, "MOUSEWHEELUP", "SalvagerTrackerDEButton")
            SetOverrideBindingClick(bindOwner, true, "MOUSEWHEELDOWN", "SalvagerTrackerDEButton")
            deState.bindingActive = true
        end
    else
        ClearScrollBinding()
    end
end

------------------------------------------------------------
-- 4. Smart AH Mail Opener Helpers
------------------------------------------------------------
local function CountFreeNormalSlots()
    local free = 0
    for bag = 0, 4 do
        if C_Container and C_Container.GetContainerNumFreeSlots then
            local f, bagType = C_Container.GetContainerNumFreeSlots(bag)
            if (f or 0) > 0 and (bag == 0 or (bagType or 0) == 0) then
                free = free + f
            end
        elseif GetContainerNumFreeSlots then
            local f, bagType = GetContainerNumFreeSlots(bag)
            if (f or 0) > 0 and (bag == 0 or (bagType or 0) == 0) then
                free = free + f
            end
        end
    end
    return free
end

local CancelMailTimer
local SyncMailWatch
local StopBulkMail
local ScheduleNextMailStep
local StepWindDownLoot
local StepBulkMailLoot
local CountWaitingBoughtMail
local FindNextBoughtMail
local TakeOneBoughtMailItem
local IsMailStoppedForWindDown
local CheckMailBuffState

do
    local MAIL_MAX_ATTEMPTS = 3
    local MAIL_BULK_PACE_SEC = 0.38
    local MAIL_BULK_RETRY_SEC = 0.65
    local MAIL_BULK_TIMEOUT_SEC = 3.5
    local MAIL_WINDDOWN_RETRY_SEC = 1.5
    local MAIL_WINDDOWN_TIMEOUT_SEC = 4.5

    local function ResetInFlightState()
        mailState.waitingUpdate = false
        mailState.inFlightUntil = 0
        mailState.sawInboxUpdate = false
        mailState.lastLootAt = 0
        mailState.inFlight = nil
    end

    local function ResetSkippedMail()
        mailState.skippedSigs = {}
        mailState.skippedCount = 0
    end

    local function IsMailHeaderLootable(mailIdx)
        if not GetInboxHeaderInfo then return true, "", "", 0, nil end
        local ok, _, _, sender, subject, _, codAmount, daysLeft = pcall(GetInboxHeaderInfo, mailIdx)
        if not ok then
            return true, "", "", 0, nil
        end
        if type(codAmount) == "number" and codAmount > 0 then
            return false, sender or "", subject or "", codAmount, "COD"
        end
        if type(daysLeft) == "number" and daysLeft <= 0 then
            return false, sender or "", subject or "", codAmount or 0, "expired"
        end
        return true, sender or "", subject or "", codAmount or 0, nil
    end

    local function BuildMailAttachmentSig(mailIdx, attachIdx, link, invoiceItemName, invoiceBid, sender, subject)
        local itemKey = link and (link:match("item:([^|]+)") or link) or ""
        local attachCount = 1
        if GetInboxItem then
            local ok, _, _, _, cnt = pcall(GetInboxItem, mailIdx, attachIdx)
            if ok and type(cnt) == "number" and cnt > 0 then
                attachCount = cnt
            end
        end
        return string.format("%s|%s|%s|%s|%s|%d",
            tostring(sender or ""),
            tostring(subject or ""),
            tostring(invoiceItemName or ""),
            tostring(invoiceBid or 0),
            tostring(itemKey),
            attachCount
        )
    end

    local function ScanSigInInbox(targetSig)
        if not targetSig or not mailState.open or not GetInboxNumItems or not GetInboxInvoiceInfo or not GetInboxItemLink then
            return 0, nil, nil, nil
        end
        local numItems = GetInboxNumItems() or 0
        local maxAttach = ATTACHMENTS_MAX_RECEIVE or 16
        local skipLeft = (mailState.skippedSigs and mailState.skippedSigs[targetSig]) or 0
        local total = 0
        local firstMail, firstAttach, firstLink = nil, nil, nil
        for i = 1, numItems do
            local invoiceType, invoiceItemName, _, invoiceBid = GetInboxInvoiceInfo(i)
            if invoiceType == "buyer" then
                local lootable, sender, subject = IsMailHeaderLootable(i)
                if lootable then
                    for a = 1, maxAttach do
                        local link = GetInboxItemLink(i, a)
                        if link then
                            local sig = BuildMailAttachmentSig(i, a, link, invoiceItemName, invoiceBid, sender, subject)
                            if sig == targetSig then
                                total = total + 1
                                if skipLeft > 0 then
                                    skipLeft = skipLeft - 1
                                elseif not firstMail then
                                    firstMail, firstAttach, firstLink = i, a, link
                                end
                            end
                        end
                    end
                end
            end
        end
        return total, firstMail, firstAttach, firstLink
    end

    local function SkipInFlightMail(reason)
        local inf = mailState.inFlight
        if not inf then return end
        mailState.skippedSigs = mailState.skippedSigs or {}
        mailState.skippedSigs[inf.sig] = (mailState.skippedSigs[inf.sig] or 0) + 1
        mailState.skippedCount = (mailState.skippedCount or 0) + 1
        local label = inf.link or inf.itemName or "AH mail"
        print(string.format("|cffffaa00[Disenchanting Suite]|r Skipped stuck mail (%s): %s.", reason or "timeout", label))
        ResetInFlightState()
    end

    local function ArmMailWatchdog(delaySec, isWindDown)
        CancelMailTimer()
        if not (C_Timer and C_Timer.NewTimer) then return end
        mailState.timer = C_Timer.NewTimer(math.max(0.05, delaySec or 0.35), function()
            mailState.timer = nil
            if not mailState.running then return end
            if isWindDown or mailState.windDown then
                StepWindDownLoot()
            else
                StepBulkMailLoot()
            end
        end)
    end

    local function ReconcileInFlightMail(isWindDown)
        local inf = mailState.inFlight
        if not inf then return "ready" end

        local now = GetTime()
        local currCount, mailIdx, attachIdx, link = ScanSigInInbox(inf.sig)
        if currCount < (inf.sigCountBefore or 1) then
            mailState.lootedCount = (mailState.lootedCount or 0) + 1
            ResetInFlightState()
            return "ready"
        end
        if not mailIdx then
            -- Unskipped copy is no longer present (e.g., expired or turned COD/unlootable)
            ResetInFlightState()
            return "ready"
        end

        local timeoutSec = isWindDown and MAIL_WINDDOWN_TIMEOUT_SEC or MAIL_BULK_TIMEOUT_SEC
        local elapsed = now - (inf.startedAt or now)
        if (inf.nextRetryAt or 0) > now and elapsed < timeoutSec then
            local waitLeft = math.min(inf.nextRetryAt - now, timeoutSec - elapsed)
            if not mailState.timer then
                ArmMailWatchdog(math.max(0.05, waitLeft), isWindDown)
            end
            return "waiting"
        end

        local maxAttempts = inf.maxAttempts or MAIL_MAX_ATTEMPTS
        if (inf.attempts or 0) >= maxAttempts or elapsed >= timeoutSec then
            local reason
            if inf.lastErr then
                reason = "take error"
            elseif elapsed >= timeoutSec then
                reason = string.format("timed out after %.1fs", elapsed)
            else
                reason = string.format("unlootable after %d attempts", inf.attempts or 0)
            end
            SkipInFlightMail(reason)
            return "ready"
        end

        return "retry", mailIdx, attachIdx, link
    end

    local function IssueMailLoot(mailIdx, attachIdx, link, meta, isWindDown, isRetry)
        local now = GetTime()
        local retrySec = isWindDown and MAIL_WINDDOWN_RETRY_SEC or MAIL_BULK_RETRY_SEC
        local timeoutSec = isWindDown and MAIL_WINDDOWN_TIMEOUT_SEC or MAIL_BULK_TIMEOUT_SEC
        local inf = mailState.inFlight

        if isRetry and inf then
            inf.mailIdx = mailIdx
            inf.attachIdx = attachIdx
            inf.link = link or inf.link
            inf.attempts = (inf.attempts or 0) + 1
            inf.lastAttemptAt = now
            inf.nextRetryAt = now + retrySec
            inf.lastErr = nil
        else
            local sig = meta and meta.sig
            local sigCount = sig and select(1, ScanSigInInbox(sig)) or 1
            if sigCount < 1 then sigCount = 1 end
            inf = {
                sig = sig or string.format("fallback|%d|%d|%s", mailIdx, attachIdx, tostring(link or "")),
                link = link,
                itemName = meta and meta.itemName or nil,
                mailIdx = mailIdx,
                attachIdx = attachIdx,
                sigCountBefore = sigCount,
                startedAt = now,
                lastAttemptAt = now,
                nextRetryAt = now + retrySec,
                attempts = 1,
                maxAttempts = MAIL_MAX_ATTEMPTS,
                lastErr = nil,
            }
            mailState.inFlight = inf
        end

        mailState.waitingUpdate = not isWindDown
        mailState.inFlightUntil = isWindDown and (now + retrySec) or 0
        mailState.lastLootAt = now
        mailState.sawInboxUpdate = false
        if not isWindDown then
            mailState.statusNote = nil
        end

        local ok, err = pcall(TakeInboxItem, mailIdx, attachIdx)
        if not ok then
            inf.lastErr = tostring(err or "error")
        end

        if RefreshMailUI then
            pcall(RefreshMailUI)
        end

        local elapsed = now - (inf.startedAt or now)
        local remainingTimeout = math.max(0.05, timeoutSec - elapsed)
        ArmMailWatchdog(math.min(retrySec, remainingTimeout), isWindDown)
    end

    mailState.ResetInFlight = ResetInFlightState
    mailState.ResetSkipped = ResetSkippedMail
    mailState.SkipInFlight = SkipInFlightMail

    function mailState.HandleInboxUpdate()
        if not mailState.open then return end
        if mailState.running and not CheckMailBuffState() and not IsMailStoppedForWindDown() then
            if mailState.windDown then
                mailState.sawInboxUpdate = true
            elseif mailState.inFlight then
                local currCount = ScanSigInInbox(mailState.inFlight.sig)
                if currCount < (mailState.inFlight.sigCountBefore or 1) then
                    mailState.lootedCount = (mailState.lootedCount or 0) + 1
                    ResetInFlightState()
                    ScheduleNextMailStep(MAIL_BULK_PACE_SEC)
                end
            elseif mailState.waitingUpdate then
                mailState.waitingUpdate = false
                ScheduleNextMailStep(MAIL_BULK_PACE_SEC)
            end
        end
        RefreshMailUI()
    end

    function mailState.HandleMailError(msg)
        if not mailState.running or not mailState.inFlight then return false end
        if type(msg) ~= "string" or IsSecret(msg) then return false end
        if (GetTime() - (mailState.inFlight.lastAttemptAt or 0)) > 2.5 then return false end
        if ERR_ITEM_MAX_COUNT and msg == ERR_ITEM_MAX_COUNT then
            SkipInFlightMail("max carry count / unique")
            if mailState.windDown then
                ArmMailWatchdog(0.15, true)
            else
                ScheduleNextMailStep(0.15)
            end
            if RefreshMailUI then RefreshMailUI() end
            return true
        end
        return false
    end

    CountWaitingBoughtMail = function()
        if not mailState.open or not GetInboxNumItems then return 0 end
        local numItems = GetInboxNumItems() or 0
        local count = 0
        local maxAttach = ATTACHMENTS_MAX_RECEIVE or 16
        local skipped = mailState.skippedSigs
        local useSkip = mailState.running and skipped and next(skipped) ~= nil
        local skipLeft = useSkip and {} or nil
        for i = 1, numItems do
            local invoiceType, invoiceItemName, _, invoiceBid = GetInboxInvoiceInfo and GetInboxInvoiceInfo(i)
            if invoiceType == "buyer" and GetInboxItemLink then
                local lootable, sender, subject = IsMailHeaderLootable(i)
                if lootable then
                    local hasUnskipped = false
                    for a = 1, maxAttach do
                        local link = GetInboxItemLink(i, a)
                        if link then
                            if useSkip then
                                local sig = BuildMailAttachmentSig(i, a, link, invoiceItemName, invoiceBid, sender, subject)
                                local rem = skipLeft[sig]
                                if rem == nil then rem = skipped[sig] or 0 end
                                if rem > 0 then
                                    skipLeft[sig] = rem - 1
                                else
                                    hasUnskipped = true
                                end
                            else
                                hasUnskipped = true
                                break
                            end
                        end
                    end
                    if hasUnskipped then
                        count = count + 1
                    end
                end
            end
        end
        return count
    end

    FindNextBoughtMail = function(preferGear, respectSkipped)
        if not mailState.open or not GetInboxNumItems or not GetInboxInvoiceInfo or not GetInboxItemLink then
            return nil
        end
        local numItems = GetInboxNumItems() or 0
        local maxAttach = ATTACHMENTS_MAX_RECEIVE or 16
        local fallbackMail, fallbackAttach, fallbackLink, fallbackMeta = nil, nil, nil, nil
        local instantFn = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
        local skipped = respectSkipped and mailState.skippedSigs or nil
        local useSkip = skipped and next(skipped) ~= nil
        local skipLeft = useSkip and {} or nil

        for i = 1, numItems do
            local invoiceType, invoiceItemName, _, invoiceBid = GetInboxInvoiceInfo(i)
            if invoiceType == "buyer" then
                local lootable, sender, subject = IsMailHeaderLootable(i)
                if lootable then
                    for a = 1, maxAttach do
                        local link = GetInboxItemLink(i, a)
                        if link then
                            local sig = BuildMailAttachmentSig(i, a, link, invoiceItemName, invoiceBid, sender, subject)
                            local isSkipped = false
                            if useSkip then
                                local rem = skipLeft[sig]
                                if rem == nil then rem = skipped[sig] or 0 end
                                if rem > 0 then
                                    skipLeft[sig] = rem - 1
                                    isSkipped = true
                                end
                            end
                            if not isSkipped then
                                local meta = { sig = sig, itemName = invoiceItemName }
                                if not preferGear then
                                    return i, a, link, meta
                                end
                                if not fallbackMail then
                                    fallbackMail, fallbackAttach, fallbackLink, fallbackMeta = i, a, link, meta
                                end
                                local idStr = link:match("item:(%d+)")
                                local itemID = idStr and tonumber(idStr) or nil
                                if itemID and instantFn then
                                    local _, _, _, equipLoc, _, classID, subclassID = instantFn(itemID)
                                    if (classID == CLASS_ARMOR and subclassID ~= COSMETIC_SUBCLASS and not (equipLoc and NO_DE_EQUIPLOC[equipLoc]))
                                        or (classID == CLASS_WEAPON and subclassID ~= FISHING_POLE_SUBCLASS) then
                                        return i, a, link, meta
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
        return fallbackMail, fallbackAttach, fallbackLink, fallbackMeta
    end

    CancelMailTimer = function()
        if mailState.timer then
            mailState.timer:Cancel()
            mailState.timer = nil
        end
    end

    StopBulkMail = function(reasonNote, triggerAlert)
        CancelMailTimer()
        mailState.running = false
        mailState.windDown = false
        mailState.pausedFull = false
        ResetInFlightState()
        if reasonNote then
            mailState.statusNote = reasonNote
        end
        if deState.ClearBagFullAlert then
            deState.ClearBagFullAlert(true)
        end
        if triggerAlert then
            SafePlayAlert()
        end
        if SyncMailWatch then SyncMailWatch() end
        if RefreshMailUI then RefreshMailUI() end
    end

    mailState.FinishIfNoMail = function()
        if (mailState.skippedCount or 0) > 0 then
            StopBulkMail(string.format("|cffffaa00Finished — %d skipped (unlootable/COD)|r", mailState.skippedCount), false)
        else
            StopBulkMail("|cff00ff00Finished — no bought mail left|r", false)
        end
    end

    mailState.ReconcileInFlight = ReconcileInFlightMail
    mailState.IssueMailLoot = IssueMailLoot
end

IsMailStoppedForWindDown = function()
    if not deState.IsBatchSessionActive() then
        return false, nil
    end
    local hasBuff, aurasUnreadable = SafeHasSalvagerBuff()
    if aurasUnreadable then
        return mailState.windDownStopped and true or false, nil
    end
    local rem = hasBuff and SafeGetSalvagerBuffRemaining() or nil
    if hasBuff and rem ~= nil and rem <= MAIL_STOP_REMAINING_SEC then
        return true, rem
    end
    return false, rem
end

------------------------------------------------------------
-- 4b. Bag Space Full Warning Controller (banner, sound, in-panel)
------------------------------------------------------------
do
    local BAG_FULL_SOUND_COOLDOWN = 18

    local function PlayBagFullSound()
        local bf = deState.bagFull
        local now = GetTime and GetTime() or 0
        if (now - (bf.lastSoundAt or -999)) < BAG_FULL_SOUND_COOLDOWN then
            return
        end
        bf.lastSoundAt = now
        if PlaySound then
            local ok = pcall(PlaySound, 8959, "Master")
            if not ok then
                SafePlayAlert()
            end
            if C_Timer and C_Timer.After then
                C_Timer.After(0.35, function()
                    local sid = (SOUNDKIT and SOUNDKIT.READY_CHECK) or 8960
                    local ok2 = pcall(PlaySound, sid, "Master")
                    if not ok2 then pcall(PlaySound, sid) end
                end)
            end
        else
            SafePlayAlert()
        end
    end

    local function FlashBagFullRaidWarning(mode, freeSlots, keepFree, waiting)
        local bf = deState.bagFull
        local now = GetTime and GetTime() or 0
        if (now - (bf.lastRaidWarnAt or -999)) < 1.0 then
            return
        end
        if not (RaidNotice_AddMessage and RaidWarningFrame) then
            return
        end
        bf.lastRaidWarnAt = now
        local msg
        if mode == "inv_full" then
            msg = "DE Stopped — Bag Space Full (Inventory is full)"
        else
            msg = string.format("DE / Mail Stopped — Bag Space Full (%d/%d free · %d waiting)", freeSlots, keepFree, waiting)
        end
        local color = (ChatTypeInfo and ChatTypeInfo["RAID_WARNING"]) or { r = 1.0, g = 0.28, b = 0.1 }
        pcall(RaidNotice_AddMessage, RaidWarningFrame, msg, color)
    end

    function deState.IsInventoryFullError(errorType, msg)
        if type(errorType) == "number" and not IsSecret(errorType) then
            if LE_GAME_ERR_INV_FULL and errorType == LE_GAME_ERR_INV_FULL then
                return true
            end
        end
        if type(msg) == "string" and not IsSecret(msg) then
            if ERR_INV_FULL and msg == ERR_INV_FULL then
                return true
            end
            if msg:lower():find("inventory is full", 1, true) then
                return true
            end
        end
        return false
    end

    function deState.UpdateBagFullVisuals()
        local bf = deState.bagFull
        local mode = bf.mode
        local freeSlots = bf.freeSlots or 0
        local keepFree = bf.keepFree or 3
        local waiting = bf.waiting or 0
        local qCount = #deState.queue

        -- Floating center-screen warning banner
        local banner = ui.bagFullBanner
        if banner then
            if mode and not bf.dismissed then
                if mode == "inv_full" then
                    banner.titleFS:SetText("|cffff4433DE Stopped — Bag Space Full|r")
                    banner.subFS:SetText("Inventory is full. Clear bags to continue disenchanting.")
                else
                    banner.titleFS:SetText("|cffff4433DE / Mail Stopped — Bag Space Full|r")
                    banner.subFS:SetText(string.format("%d/%d free slots · %d mail waiting. Clear bags (or lower Keep Free) to resume.", freeSlots, keepFree, waiting))
                end
                banner:Show()
            else
                banner:Hide()
            end
        end

        -- Persistent in-panel warning inside DE Queue & AH Mail
        if ui.listBg then
            if mode then
                ui.listBg:SetBackdropBorderColor(1.0, 0.35, 0.15, 1.0)
            else
                ui.listBg:SetBackdropBorderColor(0.5, 0.5, 0.5, 0.9)
            end
        end

        if ui.emptyText then
            if qCount == 0 then
                if mode == "inv_full" then
                    ui.emptyText:SetTextColor(1, 1, 1, 1)
                    ui.emptyText:SetText(string.format(
                        "|cffff4433DE Stopped — Bag Space Full|r\n|cffffaa00Inventory is full (%d/%d free slots · %d mail waiting).|r\n|cffffffffClear bags to continue disenchanting.|r",
                        freeSlots, keepFree, waiting
                    ))
                elseif mode == "mail_keepfree" then
                    ui.emptyText:SetTextColor(1, 1, 1, 1)
                    ui.emptyText:SetText(string.format(
                        "|cffff4433DE / Mail Stopped — Bag Space Full|r\n|cffffaa00%d/%d free slots · %d mail waiting.|r\n|cffffffffClear bags (or lower Keep Free) to resume.|r",
                        freeSlots, keepFree, waiting
                    ))
                else
                    ui.emptyText:SetTextColor(0.5, 0.5, 0.5, 1)
                    ui.emptyText:SetText("No disenchantable Uncommon gear (ilvl 26-65) in bags.")
                end
                ui.emptyText:Show()
            else
                ui.emptyText:Hide()
            end
        end

        if ui.bagFullStrip and ui.bagFullStripText then
            local showStrip = (mode ~= nil and qCount > 0)
            if showStrip then
                if mode == "inv_full" then
                    ui.bagFullStripText:SetText(string.format(
                        "|cffff4433Bag Space Full|r |cffffaa00— inventory is full (%d/%d free). Clear bags to continue DE.|r",
                        freeSlots, keepFree
                    ))
                else
                    ui.bagFullStripText:SetText(string.format(
                        "|cffff4433Bag Space Full|r |cffffaa00(%d/%d free · %d mail waiting) — clear bags or lower Keep Free.|r",
                        freeSlots, keepFree, waiting
                    ))
                end
            end
            if InCombat() then
                if bf.stripShown ~= showStrip then
                    -- Defer frame resize and deBtn re-anchor until PLAYER_REGEN_ENABLED.
                    -- Keep the strip hidden if deBtn is still anchored directly beneath listBg
                    -- so it does not overlap the secure button during combat.
                    bf.pendingStripSync = true
                    if not showStrip or not bf.stripShown then
                        ui.bagFullStrip:Hide()
                    end
                else
                    bf.pendingStripSync = false
                    if showStrip then
                        ui.bagFullStrip:Show()
                    else
                        ui.bagFullStrip:Hide()
                    end
                end
            else
                bf.pendingStripSync = false
                if showStrip then
                    ui.bagFullStrip:Show()
                else
                    ui.bagFullStrip:Hide()
                end
                if bf.stripShown ~= showStrip then
                    bf.stripShown = showStrip
                    if ui.frame then
                        ui.frame:SetHeight(showStrip and 518 or 492)
                    end
                    if ui.deBtn then
                        ui.deBtn:ClearAllPoints()
                        if showStrip then
                            ui.deBtn:SetPoint("TOPLEFT", ui.bagFullStrip, "BOTTOMLEFT", 0, -6)
                        else
                            ui.deBtn:SetPoint("TOPLEFT", ui.listBg, "BOTTOMLEFT", 0, -8)
                        end
                    end
                end
            end
        end
    end

    function deState.ClearBagFullAlert(clearInvFull)
        local bf = deState.bagFull
        if clearInvFull then
            bf.invFullActive = false
            bf.invFullFreeSlots = 0
            bf.invFullQueueCount = 0
        end
        bf.mode = nil
        bf.dismissed = false
        bf.dismissedFreeSlots = nil
        deState.UpdateBagFullVisuals()
    end

    function deState.EvaluateBagFullAlert(forceErrInvFull)
        EnsureDEDB()
        local bf = deState.bagFull
        local freeSlots = CountFreeNormalSlots()
        local keepFree = SalvagerTrackerDB.deKeepFreeSlots or 3
        local mailboxOpen = mailState.open and (MailFrame and MailFrame:IsShown()) and true or false
        local stopWindDown = IsMailStoppedForWindDown()
        local waiting = (mailboxOpen and (mailState.running or freeSlots <= keepFree)) and CountWaitingBoughtMail() or 0
        local qCount = #deState.queue

        bf.freeSlots = freeSlots
        bf.keepFree = keepFree
        bf.waiting = waiting

        -- Auto-clear ERR_INV_FULL when bags open up or new DE gear arrives after freeing space
        if bf.invFullActive and not forceErrInvFull then
            if freeSlots > (bf.invFullFreeSlots or 0)
                or (qCount > (bf.invFullQueueCount or 0) and freeSlots > 0) then
                bf.invFullActive = false
                bf.invFullFreeSlots = 0
                bf.invFullQueueCount = 0
            end
        end

        local newMode = nil
        if bf.invFullActive then
            newMode = "inv_full"
        elseif mailboxOpen
            and mailState.running
            and not stopWindDown
            and not mailState.buffExpiredStopped
            and freeSlots <= keepFree
            and waiting > 0
            and (mailState.pausedFull or freeSlots == 0)
            and (qCount == 0 or freeSlots == 0) then
            newMode = "mail_keepfree"
        end

        local prevMode = bf.mode
        bf.mode = newMode

        if not newMode then
            bf.dismissed = false
            bf.dismissedFreeSlots = nil
        else
            local now = GetTime and GetTime() or 0
            local entered = (prevMode ~= newMode)
            if entered then
                bf.dismissed = false
                bf.dismissedFreeSlots = nil
                PlayBagFullSound()
                FlashBagFullRaidWarning(newMode, freeSlots, keepFree, waiting)
            elseif forceErrInvFull then
                bf.dismissed = false
                bf.dismissedFreeSlots = nil
                if (now - (bf.lastSoundAt or -999)) >= BAG_FULL_SOUND_COOLDOWN then
                    PlayBagFullSound()
                    FlashBagFullRaidWarning(newMode, freeSlots, keepFree, waiting)
                end
            elseif bf.dismissed and bf.dismissedFreeSlots ~= nil and freeSlots < bf.dismissedFreeSlots then
                bf.dismissed = false
                bf.dismissedFreeSlots = nil
            end
        end

        deState.UpdateBagFullVisuals()
    end
end

local function ClearWindDownStatusNote()
    if mailState.statusNote and type(mailState.statusNote) == "string" and mailState.statusNote:find("wind%-down", 1, false) then
        mailState.statusNote = nil
    end
end

CheckMailBuffState = function()
    if not deState.IsBatchSessionActive() then
        local changed = mailState.windDown or mailState.windDownAlerted or mailState.windDownStopped or mailState.buffExpiredStopped
        if changed then
            mailState.windDown = false
            mailState.windDownAlerted = false
            mailState.windDownStopped = false
            mailState.buffExpiredStopped = false
            mailState.lastWindDownSec = nil
            ClearWindDownStatusNote()
            if RefreshMailUI then RefreshMailUI() end
        end
        return false
    end
    local hasBuff, aurasUnreadable = SafeHasSalvagerBuff()
    if aurasUnreadable then
        return false
    end
    local rem = hasBuff and SafeGetSalvagerBuffRemaining() or nil

    -- Buff dropped or expired: reset wind-down pause flags cleanly
    if not hasBuff then
        local wasWindDownRunning = mailState.running and mailState.windDown
        local wasWindDownStopped = mailState.windDownStopped
        mailState.windDownAlerted = false
        mailState.windDownStopped = false
        mailState.lastWindDownSec = nil
        if wasWindDownStopped then
            ClearWindDownStatusNote()
        end
        if wasWindDownRunning then
            mailState.buffExpiredStopped = true
            StopBulkMail("|cffff4444Buff expired — mail stopped|r", false)
            print("|cffff4444[Disenchanting Suite]|r Arcane Salvager buff expired — AH mail opener stopped.")
            return true
        end
        if wasWindDownStopped and RefreshMailUI then
            RefreshMailUI()
        end
        return false
    end

    -- Buff is active and refreshed above the 10s final stop cutoff
    if rem ~= nil and rem > MAIL_STOP_REMAINING_SEC then
        if mailState.windDownStopped then
            mailState.windDownStopped = false
            mailState.buffExpiredStopped = false
            mailState.lastWindDownSec = nil
            ClearWindDownStatusNote()
            if RefreshMailUI then RefreshMailUI() end
        end
        if rem > BUFF_CUTOFF_SEC then
            mailState.windDownAlerted = false
            if mailState.windDown then
                mailState.windDown = false
                if mailState.running and not mailState.timer and not mailState.waitingUpdate then
                    ScheduleNextMailStep(0.15)
                end
            end
        end
    end

    -- Buff is active with <= 10s remaining: stop mail completely while keeping bag DE active
    if rem ~= nil and rem <= MAIL_STOP_REMAINING_SEC then
        local secLeft = math.max(0, math.ceil(rem))
        local wasStopped = mailState.windDownStopped
        mailState.windDownStopped = true
        mailState.buffExpiredStopped = false
        mailState.lastWindDownSec = secLeft
        if mailState.running then
            StopBulkMail(string.format("|cffff6600Mail stopped (wind-down: %ds left)|r", secLeft), false)
            print(string.format("|cffffaa00[Disenchanting Suite]|r %ds left on Arcane Salvager — AH mail opener stopped so remaining bag items can finish disenchanting.", secLeft))
            return true
        elseif not wasStopped and RefreshMailUI then
            RefreshMailUI()
        end
        return false
    end

    if not mailState.running then
        return false
    end

    if not mailState.windDown and rem ~= nil and rem <= BUFF_CUTOFF_SEC then
        mailState.windDown = true
        CancelMailTimer()
        mailState.waitingUpdate = false
        if not mailState.windDownAlerted then
            mailState.windDownAlerted = true
            SafePlayAlert()
            print("|cffffaa00[Disenchanting Suite]|r 2:30 left on Arcane Salvager — switched to 1-at-a-time wind-down mode.")
        end
        if RefreshMailUI then RefreshMailUI() end
        StepWindDownLoot()
    end

    return false
end

StepWindDownLoot = function()
    if not (mailState.running and mailState.windDown) then return end
    if not mailState.open or not (MailFrame and MailFrame:IsShown()) then
        StopBulkMail(nil, false)
        return
    end
    if not deState.IsBatchSessionActive() then
        mailState.windDown = false
        ScheduleNextMailStep(0.15)
        return
    end
    if CheckMailBuffState() then return end

    local stopWindDown, rem = IsMailStoppedForWindDown()
    if stopWindDown then
        local secLeft = math.max(0, math.ceil(rem or 0))
        mailState.windDownStopped = true
        StopBulkMail(string.format("|cffff6600Mail stopped (wind-down: %ds left)|r", secLeft), false)
        return
    end

    local hasBuff, aurasUnreadable = SafeHasSalvagerBuff()
    if not hasBuff or aurasUnreadable or rem == nil then
        if aurasUnreadable then
            mailState.statusNote = "|cffffaa00Wind-down paused (auras restricted)|r"
        end
        if RefreshMailUI then RefreshMailUI() end
        return
    end

    local status, retryMailIdx, retryAttachIdx, retryLink = mailState.ReconcileInFlight(true)
    if status == "waiting" then
        return
    end

    if #deState.queue > 1 then
        mailState.pausedFull = false
        if RefreshMailUI then RefreshMailUI() end
        return
    end

    EnsureDEDB()
    local keepFree = SalvagerTrackerDB.deKeepFreeSlots or 3
    local freeSlots = CountFreeNormalSlots()
    if freeSlots <= keepFree then
        mailState.pausedFull = true
        if RefreshMailUI then RefreshMailUI() end
        return
    end
    mailState.pausedFull = false

    if status == "retry" and retryMailIdx and TakeInboxItem then
        mailState.IssueMailLoot(retryMailIdx, retryAttachIdx, retryLink, nil, true, true)
        return
    end

    local mailIdx, attachIdx, link, meta = FindNextBoughtMail(true, true)
    if not mailIdx or not TakeInboxItem then
        mailState.FinishIfNoMail()
        return
    end

    mailState.IssueMailLoot(mailIdx, attachIdx, link, meta, true, false)
end

StepBulkMailLoot = function()
    mailState.timer = nil
    if not mailState.running then return end
    if not mailState.open or not (MailFrame and MailFrame:IsShown()) then
        StopBulkMail(nil, false)
        return
    end
    if not deState.IsBatchSessionActive() then
        mailState.windDown = false
    else
        if CheckMailBuffState() then return end
        if IsMailStoppedForWindDown() then
            StopBulkMail(nil, false)
            return
        end
        if mailState.windDown then
            StepWindDownLoot()
            return
        end
    end

    local status, retryMailIdx, retryAttachIdx, retryLink = mailState.ReconcileInFlight(false)
    if status == "waiting" then
        return
    end

    EnsureDEDB()
    local keepFree = SalvagerTrackerDB.deKeepFreeSlots or 3
    local freeSlots = CountFreeNormalSlots()
    if freeSlots <= keepFree then
        mailState.pausedFull = true
        mailState.waitingUpdate = false
        mailState.statusNote = string.format("|cffffaa00Paused (%d/%d free slots — DE items to resume)|r", freeSlots, keepFree)
        if RefreshMailUI then RefreshMailUI() end
        return
    end
    mailState.pausedFull = false

    if status == "retry" and retryMailIdx and TakeInboxItem then
        mailState.IssueMailLoot(retryMailIdx, retryAttachIdx, retryLink, nil, false, true)
        return
    end

    local mailIdx, attachIdx, link, meta = FindNextBoughtMail(false, true)
    if not mailIdx or not TakeInboxItem then
        mailState.FinishIfNoMail()
        return
    end

    mailState.IssueMailLoot(mailIdx, attachIdx, link, meta, false, false)
end

ScheduleNextMailStep = function(delaySec)
    CancelMailTimer()
    if not mailState.running or mailState.windDown then return end
    if IsMailStoppedForWindDown() then
        CheckMailBuffState()
        return
    end
    if C_Timer and C_Timer.NewTimer then
        mailState.timer = C_Timer.NewTimer(delaySec or 0.35, StepBulkMailLoot)
    else
        StepBulkMailLoot()
    end
end

TakeOneBoughtMailItem = function()
    if not mailState.open or not (MailFrame and MailFrame:IsShown()) then
        print("|cffffaa00[Disenchanting Suite]|r Open the Mailbox first.")
        return
    end
    local stopWindDown, rem = IsMailStoppedForWindDown()
    if stopWindDown then
        local secLeft = math.max(0, math.ceil(rem or 0))
        mailState.windDownStopped = true
        mailState.statusNote = string.format("|cffff6600Mail stopped (wind-down: %ds left)|r", secLeft)
        print(string.format("|cffffaa00[Disenchanting Suite]|r %ds left on Arcane Salvager — mail stopped for wind-down until buff refreshes or expires.", secLeft))
        if RefreshMailUI then RefreshMailUI() end
        return
    end
    EnsureDEDB()
    local keepFree = SalvagerTrackerDB.deKeepFreeSlots or 3
    local freeSlots = CountFreeNormalSlots()
    if freeSlots <= keepFree then
        mailState.statusNote = string.format("|cffffaa00Need >%d free slots (%d free now)|r", keepFree, freeSlots)
        print(string.format("|cffffaa00[Disenchanting Suite]|r Keeping %d free bag slots (%d free now) — DE an item first.", keepFree, freeSlots))
        if RefreshMailUI then RefreshMailUI() end
        return
    end
    local mailIdx, attachIdx, link = FindNextBoughtMail(true, false)
    if not mailIdx or not TakeInboxItem then
        mailState.statusNote = "|cffaaaaaaNo bought AH mail waiting|r"
        if RefreshMailUI then RefreshMailUI() end
        return
    end
    local ok = pcall(TakeInboxItem, mailIdx, attachIdx)
    if ok then
        mailState.statusNote = "|cff00ff00Looted 1 item:|r " .. (link or "AH item")
    else
        mailState.statusNote = "|cffff4444Failed to loot:|r " .. (link or "AH item")
    end
    if RefreshMailUI then RefreshMailUI() end
end

------------------------------------------------------------
-- 5. Panel Construction (SalvagerTrackerDEFrame & Never DE Popup)
------------------------------------------------------------
do
    local deFrame = CreateFrame("Frame", "SalvagerTrackerDEFrame", UIParent, "BackdropTemplate")
    deFrame:SetSize(446, 492)
    deFrame:SetPoint("CENTER")
    deFrame:SetFrameStrata("DIALOG")
    deFrame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 24,
        insets = { left = 6, right = 6, top = 6, bottom = 6 }
    })
    deFrame:SetMovable(true)
    deFrame:EnableMouse(true)
    deFrame:RegisterForDrag("LeftButton")
    deFrame:SetScript("OnDragStart", deFrame.StartMoving)
    deFrame:SetScript("OnDragStop", deFrame.StopMovingOrSizing)
    deFrame:Hide()
    if UISpecialFrames then
        table.insert(UISpecialFrames, "SalvagerTrackerDEFrame")
    end
    ui.frame = deFrame

    local closeBtn = CreateFrame("Button", nil, deFrame, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", -4, -4)

    local titleFS = deFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    titleFS:SetPoint("TOP", 0, -14)
    titleFS:SetText("DE Queue & AH Mail")

    local buffStatusFS = deFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    buffStatusFS:SetPoint("TOP", 0, -36)
    buffStatusFS:SetText("Arcane Salvager: Checking...")
    ui.buffStatusText = buffStatusFS

    local buffLockCheck = CreateFrame("CheckButton", "SalvagerTrackerDEBuffLockCheck", deFrame, "UICheckButtonTemplate")
    buffLockCheck:SetPoint("TOPLEFT", 14, -56)
    local buffLockText = _G[buffLockCheck:GetName() .. "Text"]
    if buffLockText then
        buffLockText:SetText("Lock without Arcane Salvager buff")
    end
    ui.buffLockCheck = buffLockCheck

    local neverListBtn = CreateFrame("Button", nil, deFrame, "UIPanelButtonTemplate")
    neverListBtn:SetSize(96, 22)
    neverListBtn:SetPoint("TOPRIGHT", -16, -60)
    neverListBtn:SetText("Never List (0)")
    ui.neverListBtn = neverListBtn

    local scrollCheck = CreateFrame("CheckButton", "SalvagerTrackerDEScrollCheck", deFrame, "UICheckButtonTemplate")
    scrollCheck:SetPoint("TOPLEFT", 14, -82)
    local scrollCheckText = _G[scrollCheck:GetName() .. "Text"]
    if scrollCheckText then
        scrollCheckText:SetText("Scroll to Disenchant (mouse wheel over window)")
    end
    ui.scrollCheck = scrollCheck

    local function MakeColHeader(x, width, align, text)
        local fs = deFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetPoint("TOPLEFT", x, -114)
        fs:SetWidth(width)
        fs:SetJustifyH(align)
        fs:SetText(text)
        return fs
    end

    MakeColHeader(20,  250, "LEFT",  "Queued Item (R-Click = Never DE)")
    MakeColHeader(276, 42,  "RIGHT", "iLvl")
    MakeColHeader(324, 100, "RIGHT", "Est. DE")

    local listBg = CreateFrame("Frame", nil, deFrame, "BackdropTemplate")
    listBg:SetPoint("TOPLEFT", 14, -130)
    listBg:SetSize(418, 196)
    listBg:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = false, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 }
    })
    listBg:SetBackdropColor(0.05, 0.05, 0.05, 0.95)
    listBg:SetBackdropBorderColor(0.5, 0.5, 0.5, 0.9)
    listBg:EnableMouseWheel(true)
    listBg:SetScript("OnMouseWheel", function(_, delta)
        EnsureDEDB()
        if SalvagerTrackerDB.deScrollToDE then return end
        local maxOffset = math.max(0, #deState.queue - MAX_VISIBLE_ROWS)
        deState.scrollOffset = math.max(0, math.min(maxOffset, deState.scrollOffset - delta))
        RefreshDEUI()
    end)
    ui.listBg = listBg

    local emptyFS = listBg:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyFS:SetPoint("CENTER")
    emptyFS:SetWidth(392)
    emptyFS:SetJustifyH("CENTER")
    if emptyFS.SetWordWrap then emptyFS:SetWordWrap(true) end
    emptyFS:SetText("No disenchantable Uncommon gear (ilvl 26-65) in bags.")
    ui.emptyText = emptyFS

    -- Compact warning strip anchored cleanly below listBg when items remain queued during a bag-full stop
    local bagFullStrip = CreateFrame("Frame", nil, deFrame, "BackdropTemplate")
    bagFullStrip:SetSize(418, 24)
    bagFullStrip:SetPoint("TOPLEFT", listBg, "BOTTOMLEFT", 0, -6)
    bagFullStrip:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = false, edgeSize = 10,
        insets = { left = 2, right = 2, top = 2, bottom = 2 }
    })
    bagFullStrip:SetBackdropColor(0.22, 0.04, 0.04, 0.96)
    bagFullStrip:SetBackdropBorderColor(1.0, 0.35, 0.15, 1.0)
    bagFullStrip:Hide()
    local bagFullStripText = bagFullStrip:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bagFullStripText:SetPoint("LEFT", 6, 0)
    bagFullStripText:SetPoint("RIGHT", -6, 0)
    bagFullStripText:SetJustifyH("CENTER")
    if bagFullStripText.SetWordWrap then bagFullStripText:SetWordWrap(false) end
    ui.bagFullStrip = bagFullStrip
    ui.bagFullStripText = bagFullStripText

    -- High-strata upper-center Bag Space Full banner (non-blocking, with Dismiss button)
    local bfBanner = CreateFrame("Frame", "SalvagerTrackerBagFullBanner", UIParent, "BackdropTemplate")
    bfBanner:SetSize(468, 66)
    bfBanner:SetPoint("TOP", UIParent, "TOP", 0, -145)
    bfBanner:SetFrameStrata("FULLSCREEN_DIALOG")
    bfBanner:SetFrameLevel(260)
    if bfBanner.SetToplevel then bfBanner:SetToplevel(true) end
    bfBanner:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = false, edgeSize = 14,
        insets = { left = 3, right = 3, top = 3, bottom = 3 }
    })
    bfBanner:SetBackdropColor(0.14, 0.04, 0.04, 0.96)
    bfBanner:SetBackdropBorderColor(1.0, 0.35, 0.15, 1.0)
    bfBanner:EnableMouse(true)
    bfBanner:Hide()

    local bfAccent = bfBanner:CreateTexture(nil, "ARTWORK")
    bfAccent:SetColorTexture(1.0, 0.25, 0.15, 1.0)
    bfAccent:SetWidth(4)
    bfAccent:SetPoint("TOPLEFT", 4, -4)
    bfAccent:SetPoint("BOTTOMLEFT", 4, 4)

    local bfTitleFS = bfBanner:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    bfTitleFS:SetPoint("TOPLEFT", 16, -11)
    bfTitleFS:SetPoint("RIGHT", -88, 0)
    bfTitleFS:SetJustifyH("LEFT")
    bfTitleFS:SetText("|cffff4433DE / Mail Stopped — Bag Space Full|r")
    bfBanner.titleFS = bfTitleFS

    local bfSubFS = bfBanner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bfSubFS:SetPoint("TOPLEFT", bfTitleFS, "BOTTOMLEFT", 0, -5)
    bfSubFS:SetPoint("RIGHT", -88, 0)
    bfSubFS:SetJustifyH("LEFT")
    if bfSubFS.SetWordWrap then bfSubFS:SetWordWrap(true) end
    bfBanner.subFS = bfSubFS

    local bfDismissBtn = CreateFrame("Button", nil, bfBanner, "UIPanelButtonTemplate")
    bfDismissBtn:SetSize(68, 22)
    bfDismissBtn:SetPoint("RIGHT", -12, 0)
    bfDismissBtn:SetText("Dismiss")
    bfDismissBtn:SetScript("OnClick", function()
        deState.bagFull.dismissed = true
        deState.bagFull.dismissedFreeSlots = deState.bagFull.freeSlots
        bfBanner:Hide()
    end)
    bfBanner.dismissBtn = bfDismissBtn
    ui.bagFullBanner = bfBanner

    for i = 1, MAX_VISIBLE_ROWS do
        local rowBtn = CreateFrame("Button", nil, listBg)
        rowBtn:SetSize(404, 22)
        rowBtn:SetPoint("TOPLEFT", 7, -8 - ((i - 1) * 23))
        rowBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")

        local hlTex = rowBtn:CreateTexture(nil, "HIGHLIGHT")
        hlTex:SetAllPoints()
        hlTex:SetColorTexture(1.0, 1.0, 1.0, 0.10)

        local nextTex = rowBtn:CreateTexture(nil, "BACKGROUND")
        nextTex:SetAllPoints()
        nextTex:SetColorTexture(0.2, 0.8, 0.2, 0.14)
        nextTex:Hide()
        rowBtn.nextTex = nextTex

        local iconTex = rowBtn:CreateTexture(nil, "ARTWORK")
        iconTex:SetSize(18, 18)
        iconTex:SetPoint("LEFT", 2, 0)
        rowBtn.iconTex = iconTex

        local nameFS = rowBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        nameFS:SetPoint("LEFT", iconTex, "RIGHT", 6, 0)
        nameFS:SetWidth(232)
        nameFS:SetJustifyH("LEFT")
        rowBtn.nameFS = nameFS

        local ilvlFS = rowBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        ilvlFS:SetPoint("LEFT", 262, 0)
        ilvlFS:SetWidth(42)
        ilvlFS:SetJustifyH("RIGHT")
        rowBtn.ilvlFS = ilvlFS

        local evFS = rowBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        evFS:SetPoint("LEFT", 310, 0)
        evFS:SetWidth(92)
        evFS:SetJustifyH("RIGHT")
        rowBtn.evFS = evFS

        rowBtn:SetScript("OnEnter", function(self)
            UpdateScrollBinding()
            local d = self.entry
            if not d then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if GameTooltip.SetBagItem then
                GameTooltip:SetBagItem(d.bag, d.slot)
            elseif d.link and GameTooltip.SetHyperlink then
                GameTooltip:SetHyperlink(d.link)
            end
            GameTooltip:Show()
        end)
        rowBtn:SetScript("OnLeave", function()
            GameTooltip:Hide()
            UpdateScrollBinding()
        end)
        rowBtn:SetScript("OnClick", function(self, mouseButton)
            local d = self.entry
            if not d then return end
            if mouseButton == "RightButton" then
                EnsureDEDB()
                SalvagerTrackerDB.deNeverList[d.id] = d.name or true
                if deState.preferredGuid == d.guid then
                    deState.preferredGuid = nil
                end
                print(string.format("|cffffaa00[Disenchanting Suite]|r Added %s to Never DE list.", d.link or d.name or ("Item #" .. d.id)))
                if ns.OnNoDisenchantChanged then
                    pcall(ns.OnNoDisenchantChanged, d.id)
                end
                ScanDisenchantQueue()
                UpdateSecureDEButton()
                RefreshDEUI()
                RefreshNeverUI()
            else
                deState.preferredGuid = d.guid
                ScanDisenchantQueue()
                UpdateSecureDEButton()
                RefreshDEUI()
            end
        end)

        rowBtn:Hide()
        ui.rows[i] = rowBtn
    end

    -- Secure Disenchant Button
    local deBtn = CreateFrame("Button", "SalvagerTrackerDEButton", deFrame, "SecureActionButtonTemplate, UIPanelButtonTemplate")
    deBtn:SetSize(418, 28)
    deBtn:SetPoint("TOPLEFT", listBg, "BOTTOMLEFT", 0, -8)
    deBtn:RegisterForClicks("AnyUp", "AnyDown")
    deBtn:SetAttribute("useOnKeyDown", false)
    deBtn:SetText("Queue is empty")
    deBtn:Disable()
    ui.deBtn = deBtn

    deBtn:SetScript("PreClick", function(self, _, down)
        if down then return end
        deState.preArmed = nil
        if InCombat() then return end
        if IsCastBusy() or (LootFrame and LootFrame:IsShown()) or (SpellIsTargeting and SpellIsTargeting()) then
            DisarmButton(self)
            return
        end
        if deState.IsBatchSessionActive() and SalvagerTrackerDB.deRequireBuff and not SafeHasSalvagerBuff() then
            DisarmButton(self)
            return
        end
        local top = deState.armed or deState.queue[1]
        if not (top and IsSlotSafeTarget(top.bag, top.slot, top.guid)) then
            ScanDisenchantQueue()
            top = deState.queue[1]
        end
        if top and IsSlotSafeTarget(top.bag, top.slot, top.guid)
            and self:GetAttribute("type") == "spell"
            and self:GetAttribute("target-bag") == top.bag
            and self:GetAttribute("target-slot") == top.slot then
            deState.preArmed = top
        else
            DisarmButton(self)
        end
    end)

    deBtn:SetScript("PostClick", function(self, _, down)
        if down then return end
        if deState.preArmed then
            deState.lastClick = {
                guid = deState.preArmed.guid,
                bag = deState.preArmed.bag,
                slot = deState.preArmed.slot,
                id = deState.preArmed.id,
                link = deState.preArmed.link,
                at = GetTime(),
            }
            deState.preArmed = nil
        end
    end)

    deBtn:SetScript("OnEnter", function(self)
        UpdateScrollBinding()
        local top = deState.queue[1]
        if top then
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Next Disenchant", 1, 1, 1)
            GameTooltip:AddLine(string.format("%s (iLvl %d) — Est. %s", top.link or top.name, top.ilvl or 0, SafeFormatMoney(top.ev or 0)), 0.85, 0.85, 0.85, true)
            GameTooltip:Show()
        end
    end)
    deBtn:SetScript("OnLeave", function()
        GameTooltip:Hide()
        UpdateScrollBinding()
    end)

    -- Divider above AH Mail Strip
    local mailDiv = deFrame:CreateTexture(nil, "ARTWORK")
    mailDiv:SetColorTexture(0.5, 0.5, 0.5, 0.35)
    mailDiv:SetSize(418, 1)
    mailDiv:SetPoint("TOPLEFT", deBtn, "BOTTOMLEFT", 0, -10)

    local mailTitle = deFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    mailTitle:SetPoint("TOPLEFT", mailDiv, "BOTTOMLEFT", 2, -8)
    mailTitle:SetText("AH Mail Opener")

    local mailStatusFS = deFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    mailStatusFS:SetPoint("LEFT", mailTitle, "RIGHT", 10, 0)
    mailStatusFS:SetWidth(300)
    mailStatusFS:SetJustifyH("LEFT")
    mailStatusFS:SetText("|cff888888Mailbox closed|r")
    ui.mailStatusText = mailStatusFS

    local openMailBtn = CreateFrame("Button", nil, deFrame, "UIPanelButtonTemplate")
    openMailBtn:SetSize(142, 24)
    openMailBtn:SetPoint("TOPLEFT", mailTitle, "BOTTOMLEFT", -2, -10)
    openMailBtn:SetText("Open Bought Mail")
    openMailBtn:Disable()
    ui.openMailBtn = openMailBtn

    local takeOneBtn = CreateFrame("Button", nil, deFrame, "UIPanelButtonTemplate")
    takeOneBtn:SetSize(74, 24)
    takeOneBtn:SetPoint("LEFT", openMailBtn, "RIGHT", 6, 0)
    takeOneBtn:SetText("Take 1")
    takeOneBtn:Disable()
    ui.takeOneBtn = takeOneBtn

    local keepLbl = deFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    keepLbl:SetPoint("LEFT", takeOneBtn, "RIGHT", 12, 0)
    keepLbl:SetText("Keep Free:")

    local keepMinus = CreateFrame("Button", nil, deFrame, "UIPanelButtonTemplate")
    keepMinus:SetSize(22, 22)
    keepMinus:SetPoint("LEFT", keepLbl, "RIGHT", 6, 0)
    keepMinus:SetText("-")

    local keepValFS = deFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    keepValFS:SetPoint("LEFT", keepMinus, "RIGHT", 4, 0)
    keepValFS:SetWidth(24)
    keepValFS:SetJustifyH("CENTER")
    keepValFS:SetText("3")
    ui.keepValFS = keepValFS

    local keepPlus = CreateFrame("Button", nil, deFrame, "UIPanelButtonTemplate")
    keepPlus:SetSize(22, 22)
    keepPlus:SetPoint("LEFT", keepValFS, "RIGHT", 4, 0)
    keepPlus:SetText("+")

    local mailGuideFS = deFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    mailGuideFS:SetPoint("TOPLEFT", openMailBtn, "BOTTOMLEFT", 2, -7)
    mailGuideFS:SetWidth(414)
    mailGuideFS:SetJustifyH("LEFT")
    if mailGuideFS.SetWordWrap then mailGuideFS:SetWordWrap(false) end
    mailGuideFS:SetText("|cffffd100Tip:|r |cffffffffLeave mailbox open, press |r|cffffd100Open Bought Mail|r|cffffffff, then disenchant.|r")

    local mailHintFS = deFrame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    mailHintFS:SetPoint("TOPLEFT", mailGuideFS, "BOTTOMLEFT", 0, -4)
    mailHintFS:SetWidth(414)
    mailHintFS:SetJustifyH("LEFT")
    mailHintFS:SetText("At 2:30 left switches to 1-at-a-time wind-down; stops mail at 10s left.")

    -- Never DE List Modal Popup
    local nf = CreateFrame("Frame", "SalvagerTrackerDENeverFrame", UIParent, "BackdropTemplate")
    nf:SetSize(340, 290)
    nf:SetPoint("CENTER")
    nf:SetFrameStrata("FULLSCREEN_DIALOG")
    nf:SetFrameLevel(220)
    if nf.SetToplevel then nf:SetToplevel(true) end
    nf:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = false, edgeSize = 24,
        insets = { left = 6, right = 6, top = 6, bottom = 6 }
    })
    nf:SetBackdropColor(0.06, 0.06, 0.08, 1.0)
    nf:SetMovable(true)
    nf:EnableMouse(true)
    nf:RegisterForDrag("LeftButton")
    nf:SetScript("OnDragStart", nf.StartMoving)
    nf:SetScript("OnDragStop", nf.StopMovingOrSizing)
    nf:Hide()
    if UISpecialFrames then
        table.insert(UISpecialFrames, "SalvagerTrackerDENeverFrame")
    end
    ui.neverFrame = nf

    local nfClose = CreateFrame("Button", nil, nf, "UIPanelCloseButton")
    nfClose:SetPoint("TOPRIGHT", -4, -4)

    local nfTitle = nf:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    nfTitle:SetPoint("TOP", 0, -14)
    nfTitle:SetText("Never Disenchant List")

    local nfEmpty = nf:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    nfEmpty:SetPoint("CENTER", 0, 6)
    nfEmpty:SetText("Never DE list is empty.\nRight-click any queued item to add it.")
    ui.neverEmpty = nfEmpty

    local neverScrollOffset = 0
    nf:EnableMouseWheel(true)
    nf:SetScript("OnMouseWheel", function(_, delta)
        local n = #ui.neverItems
        local maxOff = math.max(0, n - 7)
        neverScrollOffset = math.max(0, math.min(maxOff, neverScrollOffset - delta))
        RefreshNeverUI()
    end)

    for i = 1, 7 do
        local row = CreateFrame("Frame", nil, nf)
        row:SetSize(308, 22)
        row:SetPoint("TOPLEFT", 16, -46 - ((i - 1) * 24))

        local txt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        txt:SetPoint("LEFT", 2, 0)
        txt:SetWidth(232)
        txt:SetJustifyH("LEFT")
        row.txt = txt

        local remBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        remBtn:SetSize(64, 20)
        remBtn:SetPoint("RIGHT", 0, 0)
        remBtn:SetText("Remove")
        remBtn:SetScript("OnClick", function(self)
            if self.itemID and SalvagerTrackerDB and SalvagerTrackerDB.deNeverList then
                SalvagerTrackerDB.deNeverList[self.itemID] = nil
                ScanDisenchantQueue()
                UpdateSecureDEButton()
                RefreshDEUI()
                RefreshNeverUI()
            end
        end)
        row.remBtn = remBtn
        row:Hide()
        ui.neverRows[i] = row
    end

    local nfClearBtn = CreateFrame("Button", nil, nf, "UIPanelButtonTemplate")
    nfClearBtn:SetSize(96, 24)
    nfClearBtn:SetPoint("BOTTOMLEFT", 16, 14)
    nfClearBtn:SetText("Clear All")
    nfClearBtn:SetScript("OnClick", function()
        EnsureDEDB()
        SalvagerTrackerDB.deNeverList = {}
        neverScrollOffset = 0
        ScanDisenchantQueue()
        UpdateSecureDEButton()
        RefreshDEUI()
        RefreshNeverUI()
    end)

    local nfDoneBtn = CreateFrame("Button", nil, nf, "UIPanelButtonTemplate")
    nfDoneBtn:SetSize(84, 24)
    nfDoneBtn:SetPoint("BOTTOMRIGHT", -16, 14)
    nfDoneBtn:SetText("Done")
    nfDoneBtn:SetScript("OnClick", function() nf:Hide() end)

    RefreshNeverUI = function()
        EnsureDEDB()
        local list = {}
        for id, name in pairs(SalvagerTrackerDB.deNeverList) do
            local resolved = (type(name) == "string" and name ~= "") and name or (SafeGetItemNameAndIcon(id) or ("Item #" .. tostring(id)))
            table.insert(list, { id = id, name = resolved })
        end
        table.sort(list, function(a, b) return a.name < b.name end)
        ui.neverItems = list

        if ui.neverListBtn then
            ui.neverListBtn:SetText(string.format("Never List (%d)", #list))
        end

        if not nf:IsShown() then return end
        local maxOff = math.max(0, #list - 7)
        if neverScrollOffset > maxOff then neverScrollOffset = maxOff end

        if #list == 0 then
            nfEmpty:Show()
        else
            nfEmpty:Hide()
        end
        for i = 1, 7 do
            local row = ui.neverRows[i]
            local entry = list[i + neverScrollOffset]
            if entry then
                row.txt:SetText(string.format("%s  |cff888888(#%d)|r", entry.name, entry.id))
                row.remBtn.itemID = entry.id
                row:Show()
            else
                row.remBtn.itemID = nil
                row:Hide()
            end
        end
    end

    -- Control Callbacks
    buffLockCheck:SetScript("OnClick", function(self)
        EnsureDEDB()
        SalvagerTrackerDB.deRequireBuff = self:GetChecked() and true or false
        UpdateSecureDEButton()
        RefreshDEUI()
    end)

    scrollCheck:SetScript("OnClick", function(self)
        EnsureDEDB()
        SalvagerTrackerDB.deScrollToDE = self:GetChecked() and true or false
        UpdateScrollBinding()
        RefreshDEUI()
    end)

    neverListBtn:SetScript("OnClick", function()
        if nf:IsShown() then
            nf:Hide()
        else
            RefreshNeverUI()
            nf:Show()
        end
    end)

    openMailBtn:SetScript("OnClick", function()
        if not mailState.open then return end
        if mailState.running then
            mailState.windDownAlerted = false
            mailState.buffExpiredStopped = false
            mailState.ResetSkipped()
            StopBulkMail("|cffffaa00Mail stopped|r", false)
            return
        end
        local stopWindDown, rem = IsMailStoppedForWindDown()
        if stopWindDown then
            local secLeft = math.max(0, math.ceil(rem or 0))
            mailState.windDownStopped = true
            mailState.statusNote = string.format("|cffff6600Mail stopped (wind-down: %ds left)|r", secLeft)
            RefreshMailUI()
            return
        end
        mailState.windDown = false
        mailState.windDownAlerted = false
        mailState.windDownStopped = false
        mailState.buffExpiredStopped = false
        mailState.statusNote = nil
        mailState.ResetSkipped()
        mailState.ResetInFlight()
        mailState.running = true
        mailState.pausedFull = false
        if deState.ClearBagFullAlert then deState.ClearBagFullAlert(false) end
        if SyncMailWatch then SyncMailWatch() end
        if CheckMailBuffState() then return end
        RefreshMailUI()
        StepBulkMailLoot()
    end)

    takeOneBtn:SetScript("OnClick", function()
        TakeOneBoughtMailItem()
    end)

    keepMinus:SetScript("OnClick", function()
        EnsureDEDB()
        SalvagerTrackerDB.deKeepFreeSlots = math.max(0, (SalvagerTrackerDB.deKeepFreeSlots or 3) - 1)
        if mailState.running and mailState.pausedFull and not IsMailStoppedForWindDown()
            and CountFreeNormalSlots() > SalvagerTrackerDB.deKeepFreeSlots then
            mailState.pausedFull = false
            ScheduleNextMailStep(0.1)
        else
            RefreshMailUI()
        end
    end)

    keepPlus:SetScript("OnClick", function()
        EnsureDEDB()
        SalvagerTrackerDB.deKeepFreeSlots = math.min(20, (SalvagerTrackerDB.deKeepFreeSlots or 3) + 1)
        RefreshMailUI()
    end)

    deFrame:SetScript("OnEnter", UpdateScrollBinding)
    deFrame:SetScript("OnLeave", UpdateScrollBinding)
    deFrame:SetScript("OnShow", function()
        EnsureDEDB()
        buffLockCheck:SetChecked(SalvagerTrackerDB.deRequireBuff)
        scrollCheck:SetChecked(SalvagerTrackerDB.deScrollToDE)
        ScanDisenchantQueue()
        UpdateSecureDEButton()
        RefreshDEUI()
        RefreshNeverUI()
        RefreshMailUI()
        UpdateScrollBinding()
    end)
    deFrame:SetScript("OnHide", function()
        nf:Hide()
        ClearScrollBinding()
    end)

    deFrame:SetScript("OnUpdate", function(_, elapsed)
        deState.hoverAccum = (deState.hoverAccum or 0) + elapsed
        if deState.hoverAccum < 0.15 then return end
        deState.hoverAccum = 0

        if SalvagerTrackerDB and SalvagerTrackerDB.deScrollToDE then
            UpdateScrollBinding()
        end
        if deState.IsBatchSessionActive() then
            if mailState.open or mailState.running then
                CheckMailBuffState()
                if mailState.open and mailState.windDownStopped and ui.mailStatusText then
                    local _, remStop = IsMailStoppedForWindDown()
                    if remStop ~= nil then
                        local secLeft = math.max(0, math.ceil(remStop))
                        if secLeft ~= mailState.lastWindDownSec then
                            mailState.lastWindDownSec = secLeft
                            ui.mailStatusText:SetText(string.format("|cffff6600Mail stopped (wind-down: %ds left)|r", secLeft))
                        end
                    end
                end
            end
            -- Refresh Salvager buff countdown header cleanly
            local hasBuff, aurasUnreadable = SafeHasSalvagerBuff()
            local rem = hasBuff and SafeGetSalvagerBuffRemaining() or nil
            if hasBuff then
                if rem ~= nil then
                    local col = (rem <= BUFF_CUTOFF_SEC) and "|cffffaa00" or "|cff00ff00"
                    buffStatusFS:SetText(string.format("%sSalvager Buff: %s ACTIVE|r", col, FormatClock(rem)))
                else
                    buffStatusFS:SetText("|cff00ff00Salvager Buff: ACTIVE|r")
                end
            elseif aurasUnreadable then
                buffStatusFS:SetText("|cffffaa00Salvager Buff: Restricted|r")
            else
                buffStatusFS:SetText("|cffff3333Salvager Buff: MISSING|r")
            end
        else
            if mailState.windDown or mailState.windDownAlerted or mailState.windDownStopped or mailState.buffExpiredStopped then
                CheckMailBuffState()
            end
            buffStatusFS:SetText("|cff888888Salvager Buff: Batch off|r")
        end
    end)
end

RefreshDEUI = function()
    if not ui.frame then return end
    EnsureDEDB()

    if ui.buffLockCheck then ui.buffLockCheck:SetChecked(SalvagerTrackerDB.deRequireBuff) end
    if ui.scrollCheck then ui.scrollCheck:SetChecked(SalvagerTrackerDB.deScrollToDE) end

    if ui.buffStatusText then
        if not deState.IsBatchSessionActive() then
            ui.buffStatusText:SetText("|cff888888Salvager Buff: Batch off|r")
        else
            local hasBuff, aurasUnreadable = SafeHasSalvagerBuff()
            local rem = hasBuff and SafeGetSalvagerBuffRemaining() or nil
            if hasBuff then
                if rem ~= nil then
                    local col = (rem <= BUFF_CUTOFF_SEC) and "|cffffaa00" or "|cff00ff00"
                    ui.buffStatusText:SetText(string.format("%sSalvager Buff: %s ACTIVE|r", col, FormatClock(rem)))
                else
                    ui.buffStatusText:SetText("|cff00ff00Salvager Buff: ACTIVE|r")
                end
            elseif aurasUnreadable then
                ui.buffStatusText:SetText("|cffffaa00Salvager Buff: Restricted|r")
            else
                ui.buffStatusText:SetText("|cffff3333Salvager Buff: MISSING|r")
            end
        end
    end

    local count = #deState.queue
    if count == 0 then
        ui.emptyText:Show()
    else
        ui.emptyText:Hide()
    end

    for i = 1, MAX_VISIBLE_ROWS do
        local rowBtn = ui.rows[i]
        local entry = deState.queue[i + deState.scrollOffset]
        if entry then
            rowBtn.entry = entry
            if entry.icon then
                rowBtn.iconTex:SetTexture(entry.icon)
                rowBtn.iconTex:Show()
            else
                rowBtn.iconTex:Hide()
            end
            rowBtn.nameFS:SetText("|cff1eff00" .. entry.name .. "|r")
            rowBtn.ilvlFS:SetText(tostring(entry.ilvl or ""))
            rowBtn.evFS:SetText(entry.ev > 0 and SafeFormatMoney(entry.ev) or "|cff888888-|r")
            if (i + deState.scrollOffset) == 1 then
                rowBtn.nextTex:Show()
            else
                rowBtn.nextTex:Hide()
            end
            rowBtn:Show()
        else
            rowBtn.entry = nil
            rowBtn:Hide()
        end
    end

    if deState.EvaluateBagFullAlert then
        deState.EvaluateBagFullAlert(false)
    end
    UpdateSecureDEButton()
    if RefreshNeverUI then RefreshNeverUI() end
end

RefreshMailUI = function()
    if not ui.frame then return end
    EnsureDEDB()
    local keepFree = SalvagerTrackerDB.deKeepFreeSlots or 3
    if ui.keepValFS then
        ui.keepValFS:SetText(tostring(keepFree))
    end

    local mailboxOpen = mailState.open and (MailFrame and MailFrame:IsShown())
    if not mailboxOpen then
        if ui.openMailBtn then
            ui.openMailBtn:Disable()
            ui.openMailBtn:SetText("Open Bought Mail")
        end
        if ui.takeOneBtn then ui.takeOneBtn:Disable() end
        if ui.mailStatusText then
            ui.mailStatusText:SetText(mailState.buffExpiredStopped and "|cffff4444Buff expired — mail stopped|r" or "|cff888888Mailbox closed|r")
        end
        if deState.EvaluateBagFullAlert then deState.EvaluateBagFullAlert(false) end
        return
    end

    local stopWindDown, remStop = IsMailStoppedForWindDown()
    if stopWindDown then
        local secLeft = math.max(0, math.ceil(remStop or 0))
        mailState.windDownStopped = true
        mailState.lastWindDownSec = secLeft
        if ui.openMailBtn then
            ui.openMailBtn:Disable()
            ui.openMailBtn:SetText("Open Bought Mail")
        end
        if ui.takeOneBtn then
            ui.takeOneBtn:Disable()
        end
        if ui.mailStatusText then
            ui.mailStatusText:SetText(string.format("|cffff6600Mail stopped (wind-down: %ds left)|r", secLeft))
        end
        if deState.EvaluateBagFullAlert then deState.EvaluateBagFullAlert(false) end
        return
    end

    if ui.openMailBtn then
        ui.openMailBtn:Enable()
        ui.openMailBtn:SetText(mailState.running and "Stop Mail" or "Open Bought Mail")
    end
    if ui.takeOneBtn then
        ui.takeOneBtn:Enable()
    end

    if ui.mailStatusText then
        local waiting = CountWaitingBoughtMail()
        local freeSlots = CountFreeNormalSlots()
        local skipSuffix = (mailState.skippedCount or 0) > 0
            and string.format(" · %d skipped", mailState.skippedCount) or ""
        local inf = mailState.inFlight
        local retrySuffix = (inf and (inf.attempts or 0) > 1)
            and string.format(" · retry %d/%d", inf.attempts, inf.maxAttempts or 3) or ""
        if mailState.buffExpiredStopped then
            ui.mailStatusText:SetText("|cffff4444Buff expired — mail stopped|r")
        elseif mailState.running and mailState.windDown then
            if mailState.pausedFull then
                ui.mailStatusText:SetText(string.format("|cffffaa002:30 wind-down paused (%d/%d free slots%s)|r", freeSlots, keepFree, skipSuffix))
            elseif mailState.statusNote and mailState.statusNote:find("restricted", 1, true) then
                ui.mailStatusText:SetText(mailState.statusNote)
            else
                ui.mailStatusText:SetText(string.format("|cffffaa002:30 wind-down — waiting for <= 1 in queue%s%s|r", retrySuffix, skipSuffix))
            end
        elseif mailState.running and mailState.pausedFull then
            ui.mailStatusText:SetText(string.format("|cffffaa00Paused (%d/%d free slots · %d waiting%s)|r", freeSlots, keepFree, waiting, skipSuffix))
        elseif mailState.running then
            ui.mailStatusText:SetText(string.format("|cff00ff00Looting (%d waiting · %d free slots%s%s)|r", waiting, freeSlots, retrySuffix, skipSuffix))
        elseif mailState.statusNote then
            ui.mailStatusText:SetText(mailState.statusNote)
        else
            ui.mailStatusText:SetText(string.format("|cff55ccffReady (%d bought waiting · %d free slots)|r", waiting, freeSlots))
        end
    end
    if deState.EvaluateBagFullAlert then deState.EvaluateBagFullAlert(false) end
end

function ns.ToggleDEFrame()
    if not ui.frame then return end
    if InCombat() then
        print("|cffffaa00[Disenchanting Suite]|r Cannot toggle the DE window during combat.")
        return
    end
    if ui.frame:IsShown() then
        ui.frame:Hide()
    else
        ui.frame:Show()
    end
end

------------------------------------------------------------
-- 6. Event Dispatcher (Bags, Buffs, Spellcasts, Combat, Mail)
------------------------------------------------------------
local function IsPlayerDisenchantEvent(unit, spellID)
    if unit ~= "player" then return false end
    if IsSecret(spellID) then return deState.casting end
    if spellID == DISENCHANT_SPELL then return true end
    return false
end

local deEventFrame = CreateFrame("Frame")

SyncMailWatch = function()
    if not deEventFrame then return end
    local active = deState.IsBatchSessionActive() and (mailState.open or mailState.running) and true or false
    if active then
        if not deEventFrame:GetScript("OnUpdate") then
            local accum = 0
            deEventFrame:SetScript("OnUpdate", function(_, elapsed)
                accum = accum + (elapsed or 0)
                if accum < 0.25 then return end
                accum = 0
                if not (deState.IsBatchSessionActive() and (mailState.open or mailState.running)) then
                    deEventFrame:SetScript("OnUpdate", nil)
                    return
                end
                if not (ui.frame and ui.frame:IsShown()) and not InCombat() then
                    CheckMailBuffState()
                end
            end)
        end
    else
        if deEventFrame:GetScript("OnUpdate") then
            deEventFrame:SetScript("OnUpdate", nil)
        end
    end
end
for _, ev in ipairs({
    "PLAYER_LOGIN",
    "PLAYER_ENTERING_WORLD",
    "PLAYER_REGEN_DISABLED",
    "PLAYER_REGEN_ENABLED",
    "BAG_UPDATE_DELAYED",
    "ITEM_LOCK_CHANGED",
    "PLAYER_EQUIPMENT_CHANGED",
    "UNIT_AURA",
    "UNIT_SPELLCAST_START",
    "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_SUCCEEDED",
    "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_FAILED_QUIET",
    "UNIT_SPELLCAST_INTERRUPTED",
    "UI_ERROR_MESSAGE",
    "MAIL_SHOW",
    "MAIL_CLOSED",
    "MAIL_INBOX_UPDATE",
    "PLAYER_LOGOUT",
}) do
    if ev == "UNIT_AURA" or ev:find("^UNIT_SPELLCAST") then
        if deEventFrame.RegisterUnitEvent then
            pcall(deEventFrame.RegisterUnitEvent, deEventFrame, ev, "player")
        else
            pcall(deEventFrame.RegisterEvent, deEventFrame, ev)
        end
    else
        pcall(deEventFrame.RegisterEvent, deEventFrame, ev)
    end
end

deEventFrame:SetScript("OnEvent", function(_, event, arg1, arg2, arg3)
    if event == "PLAYER_LOGIN" then
        EnsureDEDB()
        ScanDisenchantQueue()
        RefreshDEUI()
        RefreshMailUI()

    elseif event == "PLAYER_ENTERING_WORLD" then
        if C_Timer and C_Timer.After then
            C_Timer.After(1.0, function()
                if (ui.frame and ui.frame:IsShown()) or mailState.open or mailState.running then
                    ScanDisenchantQueue()
                    RefreshDEUI()
                end
            end)
        end

    elseif event == "PLAYER_REGEN_DISABLED" then
        deState.fighting = true
        ClearScrollBinding()
        if ClearOverrideBindings then
            ClearOverrideBindings(bindOwner)
        end
        if ui.deBtn and not (InCombatLockdown and InCombatLockdown()) then
            DisarmButton(ui.deBtn)
            ui.deBtn:SetText("Wait (In Combat)")
            ui.deBtn:Disable()
        end

    elseif event == "PLAYER_REGEN_ENABLED" then
        deState.fighting = false
        local didAutoOpen = false
        if mailState.pendingAutoOpen then
            mailState.pendingAutoOpen = false
            if mailState.open and deState.IsBatchSessionActive() and ui.frame and not ui.frame:IsShown() then
                ui.frame:Show()
                didAutoOpen = true
            end
        end
        if not didAutoOpen then
            if (ui.frame and ui.frame:IsShown()) or mailState.open or mailState.running then
                ScanDisenchantQueue()
                RefreshDEUI()
            end
            UpdateScrollBinding()
        end
        if deState.bagFull.pendingStripSync and deState.UpdateBagFullVisuals then
            deState.UpdateBagFullVisuals()
        end

    elseif event == "BAG_UPDATE_DELAYED" or event == "ITEM_LOCK_CHANGED" or event == "PLAYER_EQUIPMENT_CHANGED" then
        if (ui.frame and ui.frame:IsShown()) or mailState.open or mailState.running then
            ScanDisenchantQueue()
            RefreshDEUI()
        elseif deState.bagFull.mode ~= nil and deState.EvaluateBagFullAlert then
            ScanDisenchantQueue()
            deState.EvaluateBagFullAlert(false)
        end
        if mailState.open then
            CheckMailBuffState()
            if event == "BAG_UPDATE_DELAYED" and mailState.running and mailState.windDown and not IsMailStoppedForWindDown() then
                if mailState.sawInboxUpdate or (GetTime() - (mailState.lastLootAt or 0)) >= 0.4 then
                    CancelMailTimer()
                    StepWindDownLoot()
                end
            elseif mailState.running and not mailState.windDown and mailState.pausedFull
                and not IsMailStoppedForWindDown() then
                local bf = deState.bagFull
                local freeNow = CountFreeNormalSlots()
                local invFullOk = not (bf and bf.invFullActive) or freeNow > (bf.invFullFreeSlots or 0)
                if invFullOk and freeNow > (SalvagerTrackerDB.deKeepFreeSlots or 3) then
                    mailState.pausedFull = false
                    ScheduleNextMailStep(0.15)
                end
            end
            RefreshMailUI()
        end

    elseif event == "UNIT_AURA" then
        if arg1 == "player" and deState.IsBatchSessionActive() then
            if mailState.open or mailState.running then
                CheckMailBuffState()
            end
            if ui.frame and ui.frame:IsShown() then
                RefreshDEUI()
            end
        end

    elseif event == "UNIT_SPELLCAST_START" then
        if IsPlayerDisenchantEvent(arg1, arg3) then
            deState.casting = true
            deState.castStartedAt = GetTime()
            UpdateSecureDEButton()
        end

    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if IsPlayerDisenchantEvent(arg1, arg3) then
            deState.casting = false
            deState.bagFull.invFullActive = false
            deState.bagFull.invFullFreeSlots = 0
            deState.bagFull.invFullQueueCount = 0
            local c = deState.lastClick
            deState.lastClick = nil
            if c and (GetTime() - (c.at or 0)) <= 12.0 and c.guid then
                deState.doomed[c.guid] = GetTime()
                if deState.preferredGuid == c.guid then
                    deState.preferredGuid = nil
                end
            end
            if (ui.frame and ui.frame:IsShown()) or mailState.open or mailState.running then
                ScanDisenchantQueue()
                RefreshDEUI()
            end
            if mailState.open and mailState.running and mailState.windDown then
                StepWindDownLoot()
            end
            if C_Timer and C_Timer.After then
                C_Timer.After(0.2, function()
                    if (ui.frame and ui.frame:IsShown()) or mailState.open or mailState.running then
                        ScanDisenchantQueue()
                        RefreshDEUI()
                    end
                    if mailState.open and mailState.running and mailState.windDown then
                        StepWindDownLoot()
                    end
                end)
            end
        end

    elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_FAILED"
        or event == "UNIT_SPELLCAST_FAILED_QUIET" or event == "UNIT_SPELLCAST_INTERRUPTED" then
        if deState.casting or IsPlayerDisenchantEvent(arg1, arg3) then
            deState.casting = false
            if (ui.frame and ui.frame:IsShown()) or mailState.open or mailState.running then
                ScanDisenchantQueue()
                RefreshDEUI()
            end
        end

    elseif event == "UI_ERROR_MESSAGE" then
        local msg = arg2
        local c = deState.lastClick
        local isDEOrMailActive = mailState.running
            or deState.casting
            or (c and (GetTime() - (c.at or 0)) <= 4.0)
        if isDEOrMailActive and deState.IsInventoryFullError and deState.IsInventoryFullError(arg1, msg) then
            local bf = deState.bagFull
            local freeNow = CountFreeNormalSlots()
            bf.invFullActive = true
            bf.invFullFreeSlots = freeNow
            bf.invFullQueueCount = #deState.queue
            if mailState.running then
                CancelMailTimer()
                mailState.ResetInFlight()
                mailState.pausedFull = true
                mailState.statusNote = string.format("|cffffaa00Paused (inventory full · %d free slots)|r", freeNow)
            end
            if deState.EvaluateBagFullAlert then
                deState.EvaluateBagFullAlert(true)
            end
            if mailState.running and RefreshMailUI then
                RefreshMailUI()
            end
        elseif mailState.HandleMailError and mailState.HandleMailError(msg) then
            -- Handled (unique / max carry count skipped cleanly)
        elseif type(msg) == "string" and not IsSecret(msg) and c and (GetTime() - (c.at or 0)) <= 3.0 then
            if SPELL_FAILED_CANT_BE_DISENCHANTED and msg == SPELL_FAILED_CANT_BE_DISENCHANTED and c.id then
                EnsureDEDB()
                deState.lastClick = nil
                deState.noDE[c.id] = true
                local learnedName = SafeGetItemNameAndIcon(c.id, c.link)
                SalvagerTrackerDB.noDE[c.id] = (type(learnedName) == "string" and learnedName ~= "") and learnedName or true
                print(string.format("|cffffaa00[Disenchanting Suite]|r Skipped un-disenchantable item (blacklisted): %s.", c.link or ("Item #" .. c.id)))
                if ns.OnNoDisenchantChanged then
                    pcall(ns.OnNoDisenchantChanged, c.id)
                end
                ScanDisenchantQueue()
                RefreshDEUI()
            end
        end

    elseif event == "MAIL_SHOW" then
        mailState.open = true
        mailState.buffExpiredStopped = false
        mailState.windDownStopped = false
        mailState.lastWindDownSec = nil
        mailState.statusNote = nil
        if SyncMailWatch then SyncMailWatch() end
        CheckMailBuffState()
        if deState.IsBatchSessionActive() and ui.frame and not ui.frame:IsShown() then
            if InCombatLockdown and InCombatLockdown() then
                mailState.pendingAutoOpen = true
                RefreshMailUI()
            else
                mailState.pendingAutoOpen = false
                ui.frame:Show()
            end
        else
            mailState.pendingAutoOpen = false
            RefreshMailUI()
        end

    elseif event == "MAIL_CLOSED" then
        mailState.open = false
        mailState.pendingAutoOpen = false
        mailState.windDownAlerted = false
        mailState.windDownStopped = false
        mailState.lastWindDownSec = nil
        mailState.ResetSkipped()
        StopBulkMail(nil, false)
        if deState.ClearBagFullAlert then deState.ClearBagFullAlert(true) end
        if SyncMailWatch then SyncMailWatch() end

    elseif event == "PLAYER_LOGOUT" then
        mailState.open = false
        mailState.pendingAutoOpen = false
        mailState.windDownAlerted = false
        mailState.windDownStopped = false
        mailState.lastWindDownSec = nil
        mailState.ResetSkipped()
        StopBulkMail(nil, false)
        if deState.ClearBagFullAlert then deState.ClearBagFullAlert(true) end
        if SyncMailWatch then SyncMailWatch() end

    elseif event == "MAIL_INBOX_UPDATE" then
        if mailState.HandleInboxUpdate then
            mailState.HandleInboxUpdate()
        end
    end
end)

if ns and ns.sniperHooks then
    table.insert(ns.sniperHooks, function()
        if ui.frame and ui.frame:IsShown() then
            ScanDisenchantQueue()
            RefreshDEUI()
        end
    end)
end

function ns.OnBatchSessionChanged()
    if not deState.IsBatchSessionActive() then
        mailState.pendingAutoOpen = false
    end
    CheckMailBuffState()
    if SyncMailWatch then
        SyncMailWatch()
    end
    if ui.frame and ui.frame:IsShown() then
        ScanDisenchantQueue()
        UpdateSecureDEButton()
        RefreshDEUI()
        RefreshMailUI()
    elseif mailState.open then
        RefreshMailUI()
    end
end
