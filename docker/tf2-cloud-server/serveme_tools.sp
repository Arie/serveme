#include <sourcemod>
#include <sdktools>
#include <tf2>
#include <tf2_stocks>
#undef REQUIRE_EXTENSIONS
#include <tf2items>
#define REQUIRE_EXTENSIONS

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo =
{
	name        = "serveme tools",
	author      = "serveme.tf",
	description = "Player list with teams, team ready state and a few player tweaks for rcon",
	version     = "1.1",
	url         = "https://serveme.tf"
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	MarkNativeAsOptional("TF2Items_CreateItem");
	MarkNativeAsOptional("TF2Items_SetClassname");
	MarkNativeAsOptional("TF2Items_SetItemIndex");
	MarkNativeAsOptional("TF2Items_SetQuality");
	MarkNativeAsOptional("TF2Items_SetLevel");
	MarkNativeAsOptional("TF2Items_SetNumAttributes");
	MarkNativeAsOptional("TF2Items_SetAttribute");
	MarkNativeAsOptional("TF2Items_GiveNamedItem");
	return APLRes_Success;
}

Handle g_EquipWearable;

public void OnPluginStart()
{
	LoadTranslations("common.phrases");

	// EquipWearable sits right before RemoveWearable in the vtable; if the two disagree after an update, hats stay off.
	GameData shipped = new GameData("sm-tf2.games");
	GameData own = new GameData("serveme_tools.games");
	if (shipped != null && own != null)
	{
		int offset = own.GetOffset("EquipWearable");
		if (offset > 0 && offset == shipped.GetOffset("RemoveWearable") - 1)
		{
			StartPrepSDKCall(SDKCall_Player);
			PrepSDKCall_SetVirtual(offset);
			PrepSDKCall_AddParameter(SDKType_CBaseEntity, SDKPass_Pointer);
			g_EquipWearable = EndPrepSDKCall();
		}
		else
			LogError("EquipWearable offset %d does not match RemoveWearable %d, sm_givehat is off", offset, shipped.GetOffset("RemoveWearable"));
	}
	delete shipped;
	delete own;
	RegAdminCmd("sm_players", Command_Players, ADMFLAG_RCON, "sm_players - lists userid, team, class, health and name of every player");
	RegAdminCmd("sm_readyteam", Command_ReadyTeam, ADMFLAG_RCON, "sm_readyteam <red|blue|all> [0|1] - sets a team's tournament ready state");
	RegAdminCmd("sm_sethealth", Command_SetHealth, ADMFLAG_RCON, "sm_sethealth <target> <health>");
	RegAdminCmd("sm_addcond", Command_AddCond, ADMFLAG_RCON, "sm_addcond <target> <condition number> [seconds]");
	RegAdminCmd("sm_removecond", Command_RemoveCond, ADMFLAG_RCON, "sm_removecond <target> <condition number>");
	RegAdminCmd("sm_god", Command_God, ADMFLAG_RCON, "sm_god <target> <0|1|2> - 0 off, 1 takes no damage, 2 takes damage but cannot die");
	RegAdminCmd("sm_regen", Command_Regen, ADMFLAG_RCON, "sm_regen <target> - refills health and ammo");
	RegAdminCmd("sm_setuber", Command_SetUber, ADMFLAG_RCON, "sm_setuber <target> <0-100> - sets a medic's charge");
	RegAdminCmd("sm_bring", Command_Bring, ADMFLAG_RCON, "sm_bring <target> <player> - teleports target to player");
	RegAdminCmd("sm_resize", Command_Resize, ADMFLAG_RCON, "sm_resize <target> <scale> - model scale, 1.0 is normal");
	RegAdminCmd("sm_giveweapon", Command_GiveWeapon, ADMFLAG_RCON, "sm_giveweapon <target> <slot 0-2> <classname> <item index> [quality] [attribute=value,attribute=value] - needs the TF2Items extension");
	RegAdminCmd("sm_togglepause", Command_TogglePause, ADMFLAG_RCON, "sm_togglepause - pauses or unpauses the game through a player, needs sv_pausable 1");
	RegAdminCmd("sm_teleportpos", Command_TeleportPos, ADMFLAG_RCON, "sm_teleportpos <target> <x> <y> <z> - teleports target to map coordinates");
	RegAdminCmd("sm_spawnboss", Command_SpawnBoss, ADMFLAG_RCON, "sm_spawnboss <hatman|merasmus|skeleton> <player> - spawns it in front of that player");
	RegAdminCmd("sm_removebosses", Command_RemoveBosses, ADMFLAG_RCON, "sm_removebosses - removes every spawned boss and skeleton");
	RegAdminCmd("sm_givehat", Command_GiveHat, ADMFLAG_RCON, "sm_givehat <target> <item index> [quality] [attribute=value,attribute=value] - gives a cosmetic until respawn, needs the TF2Items extension");
	RegAdminCmd("sm_respawn", Command_Respawn, ADMFLAG_RCON, "sm_respawn <target> - respawns a player right away");
	RegAdminCmd("sm_stripweapons", Command_StripWeapons, ADMFLAG_RCON, "sm_stripweapons <target> - removes all weapons until the next resupply");
}

// Physics objects keep the gravity a map loads with, so do not let moon gravity into the next one.
public void OnMapEnd()
{
	ConVar gravity = FindConVar("sv_gravity");
	if (gravity.FloatValue != 800.0)
		gravity.FloatValue = 800.0;
}

static const char g_ClassNames[][] = { "none", "scout", "sniper", "soldier", "demoman", "medic", "heavy", "pyro", "spy", "engineer" };

Action Command_Players(int client, int args)
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsClientSourceTV(i) || IsClientReplay(i))
			continue;

		char team[8];
		switch (GetClientTeam(i))
		{
			case 2: team = "red";
			case 3: team = "blue";
			case 1: team = "spec";
			default: team = "none";
		}
		ReplyToCommand(client, "#%d %s %s %dhp %s%s \"%N\"", GetClientUserId(i), team, g_ClassNames[view_as<int>(TF2_GetPlayerClass(i))],
			IsPlayerAlive(i) ? GetClientHealth(i) : 0, IsPlayerAlive(i) ? "alive" : "dead", IsFakeClient(i) ? " bot" : "", i);
	}
	return Plugin_Handled;
}

int Targets(int client, int arg, int[] targets, bool alive = true)
{
	char pattern[MAX_TARGET_LENGTH], name[MAX_TARGET_LENGTH];
	bool ml;
	GetCmdArg(arg, pattern, sizeof(pattern));
	int count = ProcessTargetString(pattern, client, targets, MAXPLAYERS, alive ? COMMAND_FILTER_ALIVE : 0, name, sizeof(name), ml);
	if (count <= 0)
	{
		ReplyToTargetError(client, count);
		return 0;
	}
	return count;
}

Action Command_ReadyTeam(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "Usage: sm_readyteam <red|blue|all> [0|1]");
		return Plugin_Handled;
	}
	char which[8], state[4] = "1";
	GetCmdArg(1, which, sizeof(which));
	ReplaceString(which, sizeof(which), "@", "");
	if (args > 1)
		GetCmdArg(2, state, sizeof(state));
	bool ready = StringToInt(state) != 0;

	if (!FindConVar("mp_tournament").BoolValue)
	{
		ReplyToCommand(client, "Could not: tournament mode is off, there is nothing to ready up.");
		return Plugin_Handled;
	}
	if (FindConVar("mp_tournament_readymode").BoolValue)
	{
		ReplyToCommand(client, "Could not: per-player ready mode is on (mp_tournament_readymode 1), players have to ready up themselves.");
		return Plugin_Handled;
	}

	for (int team = 2; team <= 3; team++)
	{
		if (!(StrEqual(which, "all", false) || (team == 2 && StrEqual(which, "red", false)) || (team == 3 && (StrEqual(which, "blue", false) || StrEqual(which, "blu", false)))))
			continue;

		int member = 0;
		for (int i = 1; i <= MaxClients && !member; i++)
		{
			if (IsClientInGame(i) && GetClientTeam(i) == team)
				member = i;
		}
		if (!member)
		{
			ReplyToCommand(client, "Could not: nobody is on %s.", team == 2 ? "red" : "blue");
			continue;
		}
		FakeClientCommand(member, "tournament_readystate %d", ready ? 1 : 0);
		ReplyToCommand(client, "%s is now %s.", team == 2 ? "red" : "blue", GameRules_GetProp("m_bTeamReady", 1, team) ? "ready" : "not ready");
	}
	return Plugin_Handled;
}

Action Command_SetHealth(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "Usage: sm_sethealth <target> <health>");
		return Plugin_Handled;
	}
	int targets[MAXPLAYERS];
	int count = Targets(client, 1, targets);
	int health = GetCmdArgInt(2);
	if (health < 1)
		health = 1;
	for (int i = 0; i < count; i++)
		SetEntityHealth(targets[i], health);
	if (count)
		ReplyToCommand(client, "Set health to %d on %d player(s).", health, count);
	return Plugin_Handled;
}

bool ValidCond(int client, int cond)
{
	if (cond >= 0 && cond <= view_as<int>(TFCond_ImmuneToPushback))
		return true;
	ReplyToCommand(client, "Could not: condition numbers go from 0 to %d.", view_as<int>(TFCond_ImmuneToPushback));
	return false;
}

Action Command_AddCond(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "Usage: sm_addcond <target> <condition number> [seconds]");
		return Plugin_Handled;
	}
	int targets[MAXPLAYERS];
	int count = Targets(client, 1, targets);
	int cond = GetCmdArgInt(2);
	if (!ValidCond(client, cond))
		return Plugin_Handled;
	if (view_as<TFCond>(cond) == TFCond_HalloweenKartCage)
	{
		ReplyToCommand(client, "Could not: condition %d crashes nearby players' games.", cond);
		return Plugin_Handled;
	}
	float duration = args > 2 ? GetCmdArgFloat(3) : TFCondDuration_Infinite;
	for (int i = 0; i < count; i++)
		TF2_AddCondition(targets[i], view_as<TFCond>(cond), duration);
	if (count)
		ReplyToCommand(client, "Added condition %d to %d player(s).", cond, count);
	return Plugin_Handled;
}

Action Command_RemoveCond(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "Usage: sm_removecond <target> <condition number>");
		return Plugin_Handled;
	}
	int targets[MAXPLAYERS];
	int count = Targets(client, 1, targets);
	int cond = GetCmdArgInt(2);
	if (!ValidCond(client, cond))
		return Plugin_Handled;
	for (int i = 0; i < count; i++)
		TF2_RemoveCondition(targets[i], view_as<TFCond>(cond));
	if (count)
		ReplyToCommand(client, "Removed condition %d from %d player(s).", cond, count);
	return Plugin_Handled;
}

Action Command_God(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "Usage: sm_god <target> <0|1|2>");
		return Plugin_Handled;
	}
	int targets[MAXPLAYERS];
	int count = Targets(client, 1, targets);
	int mode = GetCmdArgInt(2);
	// m_takedamage: 2 = normal, 0 = no damage, 1 = buddha
	int takedamage = mode == 1 ? 0 : (mode == 2 ? 1 : 2);
	for (int i = 0; i < count; i++)
		SetEntProp(targets[i], Prop_Data, "m_takedamage", takedamage, 1);
	if (count)
		ReplyToCommand(client, "Set god mode %d on %d player(s).", mode, count);
	return Plugin_Handled;
}

Action Command_Regen(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "Usage: sm_regen <target>");
		return Plugin_Handled;
	}
	int targets[MAXPLAYERS];
	int count = Targets(client, 1, targets);
	for (int i = 0; i < count; i++)
		TF2_RegeneratePlayer(targets[i]);
	if (count)
		ReplyToCommand(client, "Regenerated %d player(s).", count);
	return Plugin_Handled;
}

Action Command_SetUber(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "Usage: sm_setuber <target> <0-100>");
		return Plugin_Handled;
	}
	int targets[MAXPLAYERS];
	int count = Targets(client, 1, targets);
	float level = GetCmdArgFloat(2) / 100.0;
	int changed = 0;
	for (int i = 0; i < count; i++)
	{
		int medigun = GetPlayerWeaponSlot(targets[i], 1);
		if (medigun == -1 || !HasEntProp(medigun, Prop_Send, "m_flChargeLevel"))
			continue;
		SetEntPropFloat(medigun, Prop_Send, "m_flChargeLevel", level);
		changed++;
	}
	if (count)
		ReplyToCommand(client, "Set charge on %d medic(s).", changed);
	return Plugin_Handled;
}

Action Command_Bring(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "Usage: sm_bring <target> <player>");
		return Plugin_Handled;
	}
	int targets[MAXPLAYERS];
	int count = Targets(client, 1, targets);
	char pattern[MAX_TARGET_LENGTH];
	GetCmdArg(2, pattern, sizeof(pattern));
	int dest = FindTarget(client, pattern, false, false);
	if (dest == -1 || !count)
		return Plugin_Handled;
	if (!IsPlayerAlive(dest))
	{
		ReplyToCommand(client, "%N is not alive.", dest);
		return Plugin_Handled;
	}
	float origin[3];
	GetClientAbsOrigin(dest, origin);
	for (int i = 0; i < count; i++)
	{
		if (targets[i] != dest)
			TeleportEntity(targets[i], origin, NULL_VECTOR, NULL_VECTOR);
	}
	ReplyToCommand(client, "Teleported %d player(s) to %N.", count, dest);
	return Plugin_Handled;
}

Action Command_Resize(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "Usage: sm_resize <target> <scale>");
		return Plugin_Handled;
	}
	int targets[MAXPLAYERS];
	int count = Targets(client, 1, targets);
	float scale = GetCmdArgFloat(2);
	if (scale < 0.1)
		scale = 0.1;
	if (scale > 3.0)
		scale = 3.0;
	for (int i = 0; i < count; i++)
		SetEntPropFloat(targets[i], Prop_Send, "m_flModelScale", scale);
	if (count)
		ReplyToCommand(client, "Resized %d player(s) to %.2f.", count, scale);
	return Plugin_Handled;
}

Action Command_StripWeapons(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "Usage: sm_stripweapons <target>");
		return Plugin_Handled;
	}
	int targets[MAXPLAYERS];
	int count = Targets(client, 1, targets);
	for (int i = 0; i < count; i++)
		TF2_RemoveAllWeapons(targets[i]);
	if (count)
		ReplyToCommand(client, "Stripped %d player(s).", count);
	return Plugin_Handled;
}

Action Command_Respawn(int client, int args)
{
	if (args < 1)
	{
		ReplyToCommand(client, "Usage: sm_respawn <target>");
		return Plugin_Handled;
	}
	int targets[MAXPLAYERS];
	int count = Targets(client, 1, targets, false);
	int respawned = 0;
	for (int i = 0; i < count; i++)
	{
		if (GetClientTeam(targets[i]) < 2)
			continue;
		TF2_RespawnPlayer(targets[i]);
		respawned++;
	}
	if (count)
		ReplyToCommand(client, "Respawned %d player(s).", respawned);
	return Plugin_Handled;
}

// Returns false when a pair is malformed or there are more than 15.
bool SetAttributes(Handle item, const char[] attributes)
{
	char parts[16][32], pair[2][16];
	int pairs = attributes[0] ? ExplodeString(attributes, ",", parts, sizeof(parts), sizeof(parts[])) : 0;
	if (pairs > 15)
		return false;
	// A real item has style 0, a generated one has none and misses the look its style gives (Golden Frying Pan).
	bool styled = false;
	TF2Items_SetNumAttributes(item, pairs + 1);
	for (int i = 0; i < pairs; i++)
	{
		if (ExplodeString(parts[i], "=", pair, sizeof(pair), sizeof(pair[])) != 2)
			return false;
		TrimString(pair[0]);
		TrimString(pair[1]);
		if (!pair[0][0] || !pair[1][0])
			return false;
		styled = styled || StringToInt(pair[0]) == 542;
		TF2Items_SetAttribute(item, i, StringToInt(pair[0]), StringToFloat(pair[1]));
	}
	if (styled)
		TF2Items_SetNumAttributes(item, pairs);
	else
		TF2Items_SetAttribute(item, pairs, 542, 0.0);
	return true;
}

// The item schema names some weapons per group of classes, the game wants the class's own entity.
void ClassnameFor(int client, const char[] classname, char[] buffer, int length)
{
	static const char melee[][] = { "", "tf_weapon_bat", "tf_weapon_club", "tf_weapon_shovel", "tf_weapon_bottle", "tf_weapon_bonesaw", "tf_weapon_fireaxe", "tf_weapon_fireaxe", "tf_weapon_knife", "tf_weapon_wrench" };
	TFClassType class = TF2_GetPlayerClass(client);
	strcopy(buffer, length, classname);
	if (StrEqual(classname, "saxxy"))
		strcopy(buffer, length, melee[view_as<int>(class)]);
	else if (StrEqual(classname, "tf_weapon_shotgun"))
	{
		switch (class)
		{
			case TFClass_Soldier: strcopy(buffer, length, "tf_weapon_shotgun_soldier");
			case TFClass_Pyro: strcopy(buffer, length, "tf_weapon_shotgun_pyro");
			case TFClass_Heavy: strcopy(buffer, length, "tf_weapon_shotgun_hwg");
			default: strcopy(buffer, length, "tf_weapon_shotgun_primary");
		}
	}
	else if (StrEqual(classname, "tf_weapon_pistol") && class == TFClass_Scout)
		strcopy(buffer, length, "tf_weapon_pistol_scout");
}

Action Command_GiveWeapon(int client, int args)
{
	if (args < 4)
	{
		ReplyToCommand(client, "Usage: sm_giveweapon <target> <slot 0-2> <classname> <item index> [quality] [attribute=value,attribute=value]");
		return Plugin_Handled;
	}
	if (GetFeatureStatus(FeatureType_Native, "TF2Items_CreateItem") != FeatureStatus_Available)
	{
		ReplyToCommand(client, "Could not: the TF2Items extension is not loaded on this server.");
		return Plugin_Handled;
	}
	int targets[MAXPLAYERS];
	int count = Targets(client, 1, targets);
	if (!count)
		return Plugin_Handled;

	int slot = GetCmdArgInt(2);
	char classname[64], attributes[256];
	GetCmdArg(3, classname, sizeof(classname));
	int index = GetCmdArgInt(4);
	int quality = args > 4 ? GetCmdArgInt(5) : 6;
	if (args > 5)
		GetCmdArg(6, attributes, sizeof(attributes));
	if (slot < 0 || slot > 2 || (StrContains(classname, "tf_weapon_") != 0 && !StrEqual(classname, "saxxy")))
	{
		ReplyToCommand(client, "Could not: slot is 0, 1 or 2 and the classname starts with tf_weapon_ or is saxxy.");
		return Plugin_Handled;
	}

	Handle item = TF2Items_CreateItem(OVERRIDE_ALL | FORCE_GENERATION | PRESERVE_ATTRIBUTES);
	TF2Items_SetItemIndex(item, index);
	TF2Items_SetQuality(item, quality);
	TF2Items_SetLevel(item, 1);
	if (!SetAttributes(item, attributes))
	{
		delete item;
		ReplyToCommand(client, "Could not: attributes are number=value pairs separated by commas, at most 15.");
		return Plugin_Handled;
	}

	int given = 0;
	for (int i = 0; i < count; i++)
	{
		char translated[64];
		ClassnameFor(targets[i], classname, translated, sizeof(translated));
		TF2Items_SetClassname(item, translated);
		int weapon = TF2Items_GiveNamedItem(targets[i], item);
		if (weapon == -1 || !IsValidEntity(weapon))
			continue;
		// An engineer's shotgun is his primary, the schema lists it as a secondary.
		TF2_RemoveWeaponSlot(targets[i], StrEqual(translated, "tf_weapon_shotgun_primary") ? 0 : slot);
		SetEntProp(weapon, Prop_Send, "m_bValidatedAttachedEntity", 1);
		EquipPlayerWeapon(targets[i], weapon);
		given++;
	}
	delete item;
	if (given)
		ReplyToCommand(client, "Gave %s (%d) to %d of %d player(s).", classname, index, given, count);
	else
		ReplyToCommand(client, "Could not: the game does not know weapon %s with index %d.", classname, index);
	return Plugin_Handled;
}

Action Command_TogglePause(int client, int args)
{
	if (!FindConVar("sv_pausable").BoolValue)
	{
		ReplyToCommand(client, "Could not: sv_pausable is 0.");
		return Plugin_Handled;
	}
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i))
		{
			FakeClientCommand(i, "pause");
			ReplyToCommand(client, "Sent pause as %N.", i);
			return Plugin_Handled;
		}
	}
	ReplyToCommand(client, "Could not: pausing needs a human player on the server.");
	return Plugin_Handled;
}

Action Command_TeleportPos(int client, int args)
{
	if (args < 4)
	{
		ReplyToCommand(client, "Usage: sm_teleportpos <target> <x> <y> <z>");
		return Plugin_Handled;
	}
	int targets[MAXPLAYERS];
	int count = Targets(client, 1, targets);
	float origin[3];
	for (int i = 0; i < 3; i++)
		origin[i] = GetCmdArgFloat(i + 2);
	for (int i = 0; i < count; i++)
		TeleportEntity(targets[i], origin, NULL_VECTOR, NULL_VECTOR);
	if (count)
		ReplyToCommand(client, "Teleported %d player(s) to %.0f %.0f %.0f.", count, origin[0], origin[1], origin[2]);
	return Plugin_Handled;
}

static const char g_BossNames[][] = { "hatman", "merasmus", "skeleton" };
static const char g_BossClasses[][] = { "headless_hatman", "merasmus", "tf_zombie" };

bool TraceWorldOnly(int entity, int mask)
{
	return entity == 0;
}

int CountBosses(bool remove)
{
	int count = 0;
	for (int b = 0; b < sizeof(g_BossClasses); b++)
	{
		int entity = -1;
		while ((entity = FindEntityByClassname(entity, g_BossClasses[b])) != -1)
		{
			count++;
			if (remove)
				AcceptEntityInput(entity, "Kill");
		}
	}
	return count;
}

Action Command_SpawnBoss(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "Usage: sm_spawnboss <hatman|merasmus|skeleton> <player>");
		return Plugin_Handled;
	}
	char which[16], pattern[MAX_TARGET_LENGTH], map[PLATFORM_MAX_PATH], nav[PLATFORM_MAX_PATH];
	GetCmdArg(1, which, sizeof(which));
	GetCmdArg(2, pattern, sizeof(pattern));
	int boss = -1;
	for (int b = 0; b < sizeof(g_BossNames); b++)
	{
		if (StrEqual(which, g_BossNames[b], false))
			boss = b;
	}
	if (boss == -1)
	{
		ReplyToCommand(client, "Could not: unknown boss, pick hatman, merasmus or skeleton.");
		return Plugin_Handled;
	}
	int at = FindTarget(client, pattern, false, false);
	if (at == -1)
		return Plugin_Handled;
	if (!IsPlayerAlive(at))
	{
		ReplyToCommand(client, "Could not: %N is not alive.", at);
		return Plugin_Handled;
	}
	GetCurrentMap(map, sizeof(map));
	Format(nav, sizeof(nav), "maps/%s.nav", map);
	if (!FileExists(nav, true))
	{
		ReplyToCommand(client, "Could not: %s has no navigation mesh, bosses cannot move on this map.", map);
		return Plugin_Handled;
	}
	if (CountBosses(false) >= 3)
	{
		ReplyToCommand(client, "Could not: there are already 3 bosses, remove them first.");
		return Plugin_Handled;
	}

	int entity = CreateEntityByName(g_BossClasses[boss]);
	if (entity == -1)
	{
		ReplyToCommand(client, "Could not: the game refused to create it.");
		return Plugin_Handled;
	}
	float origin[3], angles[3], forward_[3], target[3];
	GetClientAbsOrigin(at, origin);
	GetClientEyeAngles(at, angles);
	angles[0] = 0.0;
	GetAngleVectors(angles, forward_, NULL_VECTOR, NULL_VECTOR);
	origin[2] += 40.0;
	for (int i = 0; i < 3; i++)
		target[i] = origin[i] + forward_[i] * 250.0;
	TR_TraceRayFilter(origin, target, MASK_PLAYERSOLID, RayType_EndPoint, TraceWorldOnly);
	float fraction = TR_GetFraction();
	for (int i = 0; i < 3; i++)
		target[i] = origin[i] + forward_[i] * 250.0 * (fraction > 0.3 ? fraction - 0.2 : 0.1);
	TeleportEntity(entity, target, NULL_VECTOR, NULL_VECTOR);
	DispatchSpawn(entity);
	ReplyToCommand(client, "Spawned %s at %N.", g_BossNames[boss], at);
	return Plugin_Handled;
}

Action Command_RemoveBosses(int client, int args)
{
	ReplyToCommand(client, "Removed %d.", CountBosses(true));
	return Plugin_Handled;
}

// A client draws only one item per equip region and prefers the player's own, so those go.
// Boots, shields on the back and the like are weapons and stay.
void RemoveOwnCosmetics(int client)
{
	static const int wornWeapons[] = { 57, 133, 231, 405, 444, 608, 642 };
	int entity = -1;
	while ((entity = FindEntityByClassname(entity, "tf_wearable")) != -1)
	{
		if (GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity") != client)
			continue;
		char name[16];
		GetEntPropString(entity, Prop_Data, "m_iName", name, sizeof(name));
		if (StrEqual(name, "serveme_given"))
			continue;
		int index = GetEntProp(entity, Prop_Send, "m_iItemDefinitionIndex");
		bool weapon = false;
		for (int i = 0; i < sizeof(wornWeapons); i++)
			weapon = weapon || wornWeapons[i] == index;
		if (!weapon)
			TF2_RemoveWearable(client, entity);
	}
}

Action Command_GiveHat(int client, int args)
{
	if (args < 2)
	{
		ReplyToCommand(client, "Usage: sm_givehat <target> <item index> [quality] [attribute=value,attribute=value]");
		return Plugin_Handled;
	}
	if (GetFeatureStatus(FeatureType_Native, "TF2Items_CreateItem") != FeatureStatus_Available || g_EquipWearable == null)
	{
		ReplyToCommand(client, "Could not: the TF2Items extension is not loaded on this server.");
		return Plugin_Handled;
	}
	int targets[MAXPLAYERS];
	int count = Targets(client, 1, targets);
	if (!count)
		return Plugin_Handled;

	char attributes[256];
	if (args > 3)
		GetCmdArg(4, attributes, sizeof(attributes));

	Handle item = TF2Items_CreateItem(OVERRIDE_ALL | FORCE_GENERATION | PRESERVE_ATTRIBUTES);
	TF2Items_SetClassname(item, "tf_wearable");
	TF2Items_SetItemIndex(item, GetCmdArgInt(2));
	TF2Items_SetQuality(item, args > 2 ? GetCmdArgInt(3) : 6);
	TF2Items_SetLevel(item, 1);
	if (!SetAttributes(item, attributes))
	{
		delete item;
		ReplyToCommand(client, "Could not: attributes are number=value pairs separated by commas, at most 15.");
		return Plugin_Handled;
	}

	int given = 0;
	for (int i = 0; i < count; i++)
	{
		int wearable = TF2Items_GiveNamedItem(targets[i], item);
		if (wearable == -1 || !IsValidEntity(wearable))
			continue;
		RemoveOwnCosmetics(targets[i]);
		SetEntProp(wearable, Prop_Send, "m_bValidatedAttachedEntity", 1);
		SetEntPropString(wearable, Prop_Data, "m_iName", "serveme_given");
		SDKCall(g_EquipWearable, targets[i], wearable);
		given++;
	}
	delete item;
	ReplyToCommand(client, "Gave item %d to %d of %d player(s).", GetCmdArgInt(2), given, count);
	return Plugin_Handled;
}
