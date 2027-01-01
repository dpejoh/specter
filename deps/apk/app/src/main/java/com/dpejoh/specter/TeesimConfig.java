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
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/**
 * Edits TEESimulator's config.json and keeps every field it does not change.
 * TEESimulator ignores the whole file if one field is invalid, so an edit that adds a value
 * Specter does not know is refused. Such a value already in the file is kept, since a newer
 * TEESimulator may allow it.
 *
 * Usage: TeesimConfig <config> <seed> <packages.list> <command>, where command is one of
 *   set-patch | set-keybox <value>              on the default profile
 *   set-apps <list file> <profile>              creates the profile if it does not exist
 *   edit-profile <profile> <JSON of the fields to change>
 *   rename-profile <profile> <new name>
 *   delete-profile <profile>
 *   show                                        prints the fields Specter's WebUI uses
 */
public final class TeesimConfig {
    private static final String DEFAULT = "default";
    // From TEESimulator's module/webroot/js/domain/schema.js.
    private static final String PROFILE_NAME = "[A-Za-z0-9_-]{1,32}";
    private static final String KEYBOX = "[A-Za-z0-9._-]+\\.xml";
    private static final String OS_VERSION = "harvested|system_property|\\d+(\\.\\d+){0,2}";
    private static final String PATCH = "today|no|harvested|system_property"
            + "|(\\d{4}|YYYY)-(0[1-9]|1[0-2]|MM)(-(0[1-9]|[12]\\d|3[01]|DD))?";

    // config.json can also hold an IMEI, MEID and serial, which must not reach the WebUI.
    private static final String[] SHOWN_FIELDS = {"keybox", "mode", "patchLevel", "osVersion",
            "verifiedBootHash", "autoIncludeNewApps", "apps"};

    private static final String APP = "[A-Za-z0-9_.]+(@\\d{1,4})?|uid:\\d{1,9}";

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
            if (args[3].equals("show")) {
                editor.show();
            } else {
                editor.edit(Arrays.copyOfRange(args, 3, args.length));
            }
        } catch (IllegalArgumentException e) {
            System.out.println(e.getMessage());
            System.exit(1);
        } catch (Exception e) {
            System.out.println(e);
            System.exit(1);
        }
    }

    private void show() throws IOException, JSONException {
        JSONObject profiles = read().getJSONObject("profiles");
        JSONObject shown = new JSONObject();
        for (Iterator<String> ids = profiles.keys(); ids.hasNext(); ) {
            String id = ids.next();
            shown.put(id, new JSONObject(profiles.getJSONObject(id), SHOWN_FIELDS));
        }
        System.out.println(new JSONObject().put("profiles", shown));
    }

    private void edit(String[] command) throws IOException, JSONException {
        Files.createDirectories(config.getParentFile().toPath());
        Path lockFile = new File(config + ".lock").toPath();
        try (FileChannel lock = FileChannel.open(lockFile,
                StandardOpenOption.CREATE, StandardOpenOption.WRITE)) {
            lock.lock();
            JSONObject root = read();
            JSONObject profiles = root.getJSONObject("profiles");
            Map<String, List<String>> known = problems(profiles);
            if (!profiles.has(DEFAULT)) {
                JSONObject seedProfiles = parse(seed).getJSONObject("profiles");
                known.put(DEFAULT, problemsOf(seedProfiles, DEFAULT));
                addDefaultProfile(profiles, seedProfiles.getJSONObject(DEFAULT));
            }
            apply(profiles, command);
            for (Map.Entry<String, List<String>> found : problems(profiles).entrySet()) {
                String id = found.getKey();
                List<String> accepted = known.get(originOf(id, command, known.keySet()));
                for (String problem : found.getValue()) {
                    require(accepted.contains(problem), id, problem);
                    System.out.println(
                            "TEESimulator may ignore config.json: profile '" + id + "' " + problem);
                }
            }
            write(root);
        }
    }

    /** The profile whose values this one started with, before the command ran. */
    private static String originOf(String id, String[] command, Set<String> existing) {
        if (existing.contains(id)) return id;
        return command[0].equals("rename-profile") ? command[1] : DEFAULT;
    }

    private void apply(JSONObject profiles, String[] command) throws IOException, JSONException {
        JSONObject defaultProfile = profiles.getJSONObject(DEFAULT);
        switch (command[0]) {
            case "set-patch":
                setPatch(defaultProfile, command[1]);
                break;
            case "set-keybox":
                defaultProfile.put("keybox", command[1]);
                break;
            case "set-apps":
                setApps(profiles, new File(command[1]), command[2]);
                break;
            case "edit-profile":
                editProfile(profiles, command[1], new JSONObject(command[2]));
                break;
            case "rename-profile":
                requireNewName(profiles, command[2]);
                profiles.put(command[2], removeProfile(profiles, command[1]));
                break;
            case "delete-profile":
                removeProfile(profiles, command[1]);
                break;
            default:
                throw new IllegalArgumentException("unknown command " + command[0]);
        }
    }

    private void editProfile(JSONObject profiles, String id, JSONObject changes)
            throws JSONException {
        JSONObject profile = profiles.optJSONObject(id);
        require(profile != null, id, "does not exist");
        JSONObject levels = profile.optJSONObject("patchLevel");
        JSONObject changedLevels = changes.optJSONObject("patchLevel");
        if (levels != null && changedLevels != null) {
            putAll(levels, changedLevels);
            changes.put("patchLevel", levels);
        }
        putAll(profile, changes);
    }

    private static void putAll(JSONObject target, JSONObject changes) throws JSONException {
        for (Iterator<String> keys = changes.keys(); keys.hasNext(); ) {
            String key = keys.next();
            target.put(key, changes.get(key));
        }
    }

    private static void requireNewName(JSONObject profiles, String id) {
        if (!id.matches(PROFILE_NAME)) throw new IllegalArgumentException("invalid profile name " + id);
        require(!profiles.has(id), id, "already exists");
    }

    private static JSONObject removeProfile(JSONObject profiles, String id) {
        require(!id.equals(DEFAULT), id, "cannot be renamed or deleted");
        require(profiles.has(id), id, "does not exist");
        return (JSONObject) profiles.remove(id);
    }

    private static JSONObject copyOfDefault(JSONObject profiles) throws JSONException {
        JSONObject profile = new JSONObject(profiles.getJSONObject(DEFAULT).toString());
        // TEESimulator allows each of these in one profile only.
        profile.remove("apps");
        profile.remove("applyProperties");
        profile.remove("autoIncludeNewApps");
        return profile;
    }

    private void addDefaultProfile(JSONObject profiles, JSONObject profile)
            throws JSONException {
        Set<String> taken = callersOfOtherProfiles(profiles, DEFAULT);
        JSONArray free = new JSONArray();
        for (String app : apps(profile)) {
            if (!taken.contains(caller(app))) free.put(app);
        }
        profile.put("apps", free);
        profiles.put(DEFAULT, profile);
    }

    /** Apps move to a named profile from the one that has them. The default takes only free apps. */
    private void setApps(JSONObject profiles, File list, String id)
            throws IOException, JSONException {
        if (!profiles.has(id)) {
            requireNewName(profiles, id);
            profiles.put(id, copyOfDefault(profiles));
        }
        JSONObject profile = profiles.getJSONObject(id);
        Set<String> taken = id.equals(DEFAULT)
                ? callersOfOtherProfiles(profiles, id) : Collections.<String>emptySet();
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
        if (!id.equals(DEFAULT)) takeFromOtherProfiles(profiles, id, selected);
    }

    private void takeFromOtherProfiles(JSONObject profiles, String id, Set<String> moved)
            throws JSONException {
        Set<String> movedCallers = new HashSet<>();
        for (String app : moved) movedCallers.add(caller(app));
        for (Iterator<String> ids = profiles.keys(); ids.hasNext(); ) {
            String other = ids.next();
            if (other.equals(id)) continue;
            JSONObject profile = profiles.getJSONObject(other);
            JSONArray kept = new JSONArray();
            for (String app : apps(profile)) {
                if (!movedCallers.contains(caller(app))) kept.put(app);
            }
            profile.put("apps", kept);
        }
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

    private Map<String, List<String>> problems(JSONObject profiles) throws JSONException {
        Map<String, List<String>> problems = new LinkedHashMap<>();
        for (Iterator<String> ids = profiles.keys(); ids.hasNext(); ) {
            String id = ids.next();
            problems.put(id, problemsOf(profiles, id));
        }
        return problems;
    }

    /** The rules of TEESimulator canary's ConfigStore.load() that a profile breaks. */
    private List<String> problemsOf(JSONObject profiles, String id) throws JSONException {
        List<String> problems = new ArrayList<>();
        JSONObject profile = profiles.getJSONObject(id);
        List<String> apps = apps(profile);

        String keybox = profile.optString("keybox").trim();
        if (!keybox.matches(KEYBOX)) {
            problems.add("has an invalid keybox name " + keybox);
        } else if (!new File(config.getParentFile(), keybox).isFile()) {
            problems.add("needs " + keybox + ", which is not in " + config.getParent());
        }

        String mode = profile.optString("mode", "patch").trim().toLowerCase(Locale.ROOT);
        if (!mode.matches("patch|generation")) problems.add("has invalid mode " + mode);

        String bootHash = profile.optString("verifiedBootHash").trim();
        if (!bootHash.matches("|(?!0{64})[0-9a-fA-F]{64}")) {
            problems.add("has an invalid verifiedBootHash " + bootHash);
        }

        String osVersion = profile.optString("osVersion").trim();
        if (!osVersion.matches("|" + OS_VERSION)) {
            problems.add("has an invalid OS version " + osVersion);
        }

        JSONObject levels = profile.optJSONObject("patchLevel");
        if (levels == null) levels = new JSONObject();
        for (Iterator<String> parts = levels.keys(); parts.hasNext(); ) {
            String level = levels.optString(parts.next()).trim();
            if (!level.matches("|" + PATCH)) problems.add("has an invalid patch level " + level);
        }

        for (String field : new String[] {"applyProperties", "autoIncludeNewApps"}) {
            if (profile.optBoolean(field) && anotherProfileSets(profiles, id, field)) {
                problems.add("sets " + field + ", which another profile also sets");
            }
        }
        if (apps.isEmpty() && !profile.optBoolean("autoIncludeNewApps")) problems.add("has no apps");

        Set<String> taken = callersOfOtherProfiles(profiles, id);
        for (String app : apps) {
            if (!app.matches(APP)) problems.add("has invalid app " + app);
            if (taken.contains(caller(app))) {
                problems.add("targets " + app + ", which another profile also targets");
            }
        }
        return problems;
    }

    private static boolean anotherProfileSets(JSONObject profiles, String id, String field)
            throws JSONException {
        for (Iterator<String> ids = profiles.keys(); ids.hasNext(); ) {
            String other = ids.next();
            if (!other.equals(id) && profiles.getJSONObject(other).optBoolean(field)) return true;
        }
        return false;
    }

    private static void require(boolean valid, String profile, String problem) {
        if (!valid) throw new IllegalArgumentException("profile '" + profile + "' " + problem);
    }

    private Set<String> callersOfOtherProfiles(JSONObject profiles, String profile)
            throws JSONException {
        Set<String> callers = new HashSet<>();
        for (Iterator<String> ids = profiles.keys(); ids.hasNext(); ) {
            String id = ids.next();
            if (id.equals(profile)) continue;
            for (String app : apps(profiles.getJSONObject(id))) callers.add(caller(app));
        }
        return callers;
    }

    /** Entries that reach the same app (by name, uid:N or a shared uid) give the same caller. */
    private String caller(String app) {
        if (!app.matches(APP)) return app;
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
            Object entry = entries.get(i);
            if (!(entry instanceof String)) {
                throw new IllegalArgumentException("unsupported apps entry " + entry);
            }
            apps.add(((String) entry).trim());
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

    private JSONObject read() throws IOException, JSONException {
        return parse(config.length() > 0 ? config : seed);
    }

    private static JSONObject parse(File file) throws IOException, JSONException {
        String text = new String(Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8);
        JSONObject root;
        try {
            root = new JSONObject(text);
        } catch (JSONException e) {
            // The message quotes the whole file.
            throw new IllegalArgumentException(
                    e.getMessage().replaceFirst("(?s)( at character \\d+) of .*", "$1"));
        }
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
