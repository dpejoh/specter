package com.dpejoh.specter;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.IOException;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Iterator;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/**
 * Edits the "default" profile of TEESimulator's config.json and keeps everything else in it.
 * TEESimulator ignores the whole file if one field is invalid, so a result it would reject is
 * never written.
 *
 * Usage: TeesimConfig <config> <seed> <packages.list> <command> [value]
 */
public final class TeesimConfig {
    private static final String DEFAULT = "default";
    /** PATCH_RE in TEESimulator's module/webroot/js/domain/schema.js. */
    private static final String PATCH = "today|no|harvested|system_property"
            + "|(\\d{4}|YYYY)-(0[1-9]|1[0-2]|MM)(-(0[1-9]|[12]\\d|3[01]|DD))?";

    private final File config;
    private final File seed;
    private final Map<String, Integer> uids;

    private TeesimConfig(File config, File seed, Map<String, Integer> uids) {
        this.config = config;
        this.seed = seed;
        this.uids = uids;
    }

    public static void main(String[] args) {
        try {
            TeesimConfig editor = new TeesimConfig(
                    new File(args[0]), new File(args[1]), readUids(new File(args[2])));
            editor.edit(args[3], args.length > 4 ? args[4] : "");
        } catch (Exception e) {
            System.out.println(e);
            System.exit(1);
        }
    }

    private void edit(String command, String value) throws IOException, JSONException {
        Files.createDirectories(config.getParentFile().toPath());
        Path lockFile = new File(config + ".lock").toPath();
        try (FileChannel lock = FileChannel.open(lockFile,
                StandardOpenOption.CREATE, StandardOpenOption.WRITE)) {
            lock.lock();
            JSONObject root = parse(config.length() > 0 ? config : seed);
            JSONObject profiles = root.getJSONObject("profiles");
            if (!profiles.has(DEFAULT)) addDefaultProfile(profiles);
            apply(profiles, command, value);
            validate(profiles);
            write(root);
        }
    }

    private void apply(JSONObject profiles, String command, String value)
            throws IOException, JSONException {
        JSONObject profile = profiles.getJSONObject(DEFAULT);
        switch (command) {
            case "set-apps":
                setApps(profiles, new File(value));
                break;
            case "set-patch":
                setPatch(profile, value);
                break;
            case "set-mode":
                profile.put("mode", value);
                break;
            case "set-keybox":
                profile.put("keybox", value);
                break;
            default:
                throw new IllegalArgumentException("unknown command " + command);
        }
    }

    private void addDefaultProfile(JSONObject profiles) throws IOException, JSONException {
        JSONObject profile = parse(seed).getJSONObject("profiles").getJSONObject(DEFAULT);
        Set<String> taken = callersOfOtherProfiles(profiles);
        JSONArray free = new JSONArray();
        for (String app : apps(profile)) {
            if (!taken.contains(caller(app))) free.put(app);
        }
        profile.put("apps", free);
        profiles.put(DEFAULT, profile);
    }

    private void setApps(JSONObject profiles, File list) throws IOException, JSONException {
        JSONObject profile = profiles.getJSONObject(DEFAULT);
        Set<String> taken = callersOfOtherProfiles(profiles);
        Set<String> selected = new LinkedHashSet<>();
        for (String line : Files.readAllLines(list.toPath(), StandardCharsets.UTF_8)) {
            String app = line.trim().replaceFirst("[!?]$", "");
            if (app.isEmpty() || app.startsWith("[")) continue;
            if (taken.contains(caller(app))) {
                System.out.println("skipped " + app + ": another profile targets it");
            } else {
                selected.add(app);
            }
        }
        // Specter's target list cannot show uid:N and pkg@user entries, so it must not drop them.
        for (String app : apps(profile)) {
            if (app.startsWith("uid:") || app.contains("@")) selected.add(app);
        }
        profile.put("apps", new JSONArray(selected));
    }

    private static void setPatch(JSONObject profile, String patch) throws JSONException {
        if (!patch.matches(PATCH)) throw new IllegalArgumentException("invalid patch level " + patch);
        JSONObject level = profile.optJSONObject("patchLevel");
        if (level == null) level = new JSONObject();
        level.put("system", patch.replaceFirst("^(.{4}-.{2})-.{2}$", "$1"));
        level.put("vendor", patch);
        level.put("boot", patch);
        profile.put("patchLevel", level);
    }

    /** The rules of ConfigStore.load() in TEESimulator canary. */
    private void validate(JSONObject profiles) throws JSONException {
        Map<String, String> owners = new HashMap<>();
        int autoInclude = 0;
        int applyProperties = 0;
        for (Iterator<String> ids = profiles.keys(); ids.hasNext(); ) {
            String id = ids.next();
            JSONObject profile = profiles.getJSONObject(id);
            List<String> apps = apps(profile);

            String keybox = profile.optString("keybox").trim();
            require(!keybox.isEmpty(), id, "has no keybox");
            if (!new File(config.getParentFile(), keybox).isFile()) {
                System.out.println("TEESimulator ignores config.json until " + keybox + " exists");
            }

            String mode = profile.optString("mode", "patch").trim().toLowerCase(Locale.ROOT);
            require(mode.equals("patch") || mode.equals("generation"), id, "has invalid mode " + mode);

            String bootHash = profile.optString("verifiedBootHash").trim();
            require(bootHash.isEmpty() || bootHash.matches("(?!0{64})[0-9a-fA-F]{64}"),
                    id, "has an invalid verifiedBootHash");

            if (profile.optBoolean("applyProperties")) applyProperties++;
            if (profile.optBoolean("autoIncludeNewApps")) autoInclude++;
            else require(!apps.isEmpty(), id, "has no apps");

            for (String app : apps) {
                require(app.matches("[A-Za-z0-9_.]+(@\\d+)?|uid:\\d+"), id, "has invalid app " + app);
                String owner = owners.put(caller(app), id);
                require(owner == null || owner.equals(id), id, "and '" + owner + "' both target " + app);
            }
        }
        if (autoInclude > 1) throw new IllegalArgumentException("two profiles set autoIncludeNewApps");
        if (applyProperties > 1) throw new IllegalArgumentException("two profiles set applyProperties");
    }

    private static void require(boolean valid, String profile, String problem) {
        if (!valid) throw new IllegalArgumentException("profile '" + profile + "' " + problem);
    }

    private Set<String> callersOfOtherProfiles(JSONObject profiles) throws JSONException {
        Set<String> callers = new HashSet<>();
        for (Iterator<String> ids = profiles.keys(); ids.hasNext(); ) {
            String id = ids.next();
            if (id.equals(DEFAULT)) continue;
            for (String app : apps(profiles.getJSONObject(id))) callers.add(caller(app));
        }
        return callers;
    }

    /** Entries that reach the same app (by name, uid:N or a shared uid) give the same caller. */
    private String caller(String app) {
        if (app.startsWith("uid:")) return "uid:" + Integer.parseInt(app.substring(4));
        String[] nameAndUser = app.split("@", 2);
        Integer uid = uids.get(nameAndUser[0]);
        if (uid == null) return app;
        int user = nameAndUser.length > 1 ? Integer.parseInt(nameAndUser[1]) : 0;
        return "uid:" + (user * 100000 + uid % 100000);
    }

    private static List<String> apps(JSONObject profile) throws JSONException {
        List<String> apps = new ArrayList<>();
        JSONArray entries = profile.optJSONArray("apps");
        for (int i = 0; entries != null && i < entries.length(); i++) {
            apps.add(entries.getString(i).trim());
        }
        return apps;
    }

    private static Map<String, Integer> readUids(File packagesList) throws IOException {
        Map<String, Integer> uids = new HashMap<>();
        if (!packagesList.isFile()) return uids;
        for (String line : Files.readAllLines(packagesList.toPath(), StandardCharsets.UTF_8)) {
            String[] fields = line.split(" ");
            if (fields.length > 1) uids.put(fields[0], Integer.parseInt(fields[1]));
        }
        return uids;
    }

    private static JSONObject parse(File file) throws IOException, JSONException {
        String text = new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8);
        JSONObject root = new JSONObject(text);
        int version = root.optInt("version");
        if (version != 1) throw new IllegalArgumentException("unsupported config version " + version);
        return root;
    }

    private void write(JSONObject root) throws IOException, JSONException {
        File staged = new File(config + ".tmp");
        Files.write(staged.toPath(), root.toString(2).getBytes(StandardCharsets.UTF_8));
        staged.setReadable(true, false);
        Files.move(staged.toPath(), config.toPath(), StandardCopyOption.ATOMIC_MOVE);
    }
}
