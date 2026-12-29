/* Akoko Hangout — Real-Time Supabase Cloud Adapter (zero FileReader) */
(() => {
  "use strict";

  const SUPABASE_URL = "https://epytghnhcvjrpbacjwzo.supabase.co";
  const SUPABASE_KEY = "sb_publishable_jpvMVZl8xVipJCuc7aM6zQ_8898o_Kc";
  const MEDIA_BUCKET = "akoko-media";

  if (!window.supabase || typeof window.supabase.createClient !== "function") {
    console.warn("Supabase client library not loaded.");
    return;
  }

  const client = window.supabase.createClient(SUPABASE_URL, SUPABASE_KEY, {
    auth: { persistSession: false, autoRefreshToken: false },
    realtime: { params: { eventsPerSecond: 10 } }
  });

  let ready = false;
  let status = "connecting"; // "connecting" | "live" | "needs_fix" | "offline"
  let statusListeners = [];
  let pullTimer = null;
  let onRemoteState = null;

  function setStatus(next, detail = "") {
    status = next;
    statusListeners.forEach(fn => {
      try { fn(next, detail); } catch {}
    });
  }

  function dataUrlToBlob(dataUrl) {
    const parts = String(dataUrl || "").split(",");
    if (parts.length < 2) return null;
    const mimeMatch = /data:([^;]+);base64/i.exec(parts[0]);
    const mime = mimeMatch ? mimeMatch[1] : "image/jpeg";
    const binary = atob(parts[1]);
    const len = binary.length;
    const bytes = new Uint8Array(len);
    for (let i = 0; i < len; i++) bytes[i] = binary.charCodeAt(i);
    return new Blob([bytes], { type: mime });
  }

  function inferExt(mimeOrName, fallback = "bin") {
    const s = String(mimeOrName || "").toLowerCase();
    if (s.includes("png")) return "png";
    if (s.includes("webp")) return "webp";
    if (s.includes("gif")) return "gif";
    if (s.includes("mp4")) return "mp4";
    if (s.includes("quicktime") || s.endsWith(".mov")) return "mov";
    if (s.includes("webm")) return "webm";
    if (s.includes("jpeg") || s.includes("jpg")) return "jpg";
    return fallback;
  }

  async function uploadMediaBlob(blob, folder, ext) {
    const key = `${folder}/${Date.now()}_${Math.random().toString(36).slice(2, 8)}.${ext}`;
    const { error } = await client.storage.from(MEDIA_BUCKET).upload(key, blob, {
      contentType: blob.type || "application/octet-stream",
      upsert: false,
      cacheControl: "31536000"
    });
    if (error) throw error;
    const { data } = client.storage.from(MEDIA_BUCKET).getPublicUrl(key);
    return data?.publicUrl || "";
  }

  async function uploadImageSource(src, folder = "photos") {
    if (!src) return "";
    if (/^https?:\/\//i.test(src)) return src;
    try {
      const blob = dataUrlToBlob(src);
      if (!blob) return src;
      const ext = inferExt(blob.type, "jpg");
      const url = await uploadMediaBlob(blob, folder, ext);
      return url || src;
    } catch (err) {
      console.warn("Image upload to Supabase Storage failed, keeping inline:", err?.message || err);
      return src;
    }
  }

  async function uploadVideoFile(file) {
    if (!file) return "";
    const ext = inferExt(file.type || file.name, "mp4");
    return await uploadMediaBlob(file, "dm-videos", ext);
  }

  function mapMemberRow(r) {
    return {
      id: r.id,
      username: "", // Never fetched or exposed publicly
      salt: "",
      passwordHash: "",
      anonAlias: r.anon_alias || "Anon Member",
      realName: r.real_name || "",
      spot: r.spot || "",
      bio: r.bio || "Anonymous Akoko Hangout member",
      color: r.color || "#d96a2c",
      isOwner: Boolean(r.is_owner),
      identityRevealed: Boolean(r.identity_revealed),
      revealedTo: Array.isArray(r.revealed_to) ? r.revealed_to : [],
      friends: Array.isArray(r.friends) ? r.friends : [],
      joinedAt: Number(r.joined_at) || Date.now()
    };
  }

  async function fetchCloudSnapshot() {
    const [
      membersRes,
      photosRes,
      commentsRes,
      roomsRes,
      roomMsgsRes,
      dmsRes,
      dmMsgsRes,
      eventsRes,
      pollsRes
    ] = await Promise.all([
      client.from("members").select("*").order("joined_at", { ascending: true }),
      client.from("photos").select("*").order("created_at", { ascending: false }).limit(120),
      client.from("photo_comments").select("*").order("at", { ascending: true }),
      client.from("chat_rooms").select("*").order("created_at", { ascending: true }),
      client.from("chat_messages").select("*").order("created_at", { ascending: true }),
      client.from("direct_messages").select("*").order("updated_at", { ascending: false }),
      client.from("dm_messages").select("*").order("created_at", { ascending: true }),
      client.from("events").select("*").order("created_at", { ascending: false }),
      client.from("polls").select("*").order("created_at", { ascending: false })
    ]);

    const firstErr = [
      membersRes.error, photosRes.error, commentsRes.error,
      roomsRes.error, roomMsgsRes.error, dmsRes.error,
      dmMsgsRes.error, eventsRes.error, pollsRes.error
    ].find(Boolean);

    if (firstErr) {
      if (firstErr.code === "42501") {
        setStatus("needs_fix", "Run supabase-fix.sql in Supabase SQL Editor");
      } else {
        setStatus("offline", firstErr.message || "Cloud error");
      }
      throw firstErr;
    }

    ready = true;
    setStatus("live", "Live cross-phone sync active");

    // Map comments by photo_id
    const commentsByPhoto = new Map();
    (commentsRes.data || []).forEach(c => {
      if (!commentsByPhoto.has(c.photo_id)) commentsByPhoto.set(c.photo_id, []);
      commentsByPhoto.get(c.photo_id).push({
        id: c.id,
        authorId: c.author_id || null,
        author: c.author,
        text: c.text,
        at: Number(c.at) || Date.now()
      });
    });

    const photos = (photosRes.data || []).map(p => ({
      id: p.id,
      authorId: p.author_id || null,
      author: p.author,
      location: p.location || "Akoko Hangout",
      caption: p.caption,
      tag: p.tag || "Vibe",
      filter: p.filter || "none",
      src: p.src,
      isSample: Boolean(p.is_sample),
      reactions: p.reactions || { "❤️": 0, "🔥": 0, "🎉": 0, "😍": 0 },
      createdAt: Number(p.created_at) || Date.now(),
      comments: commentsByPhoto.get(p.id) || []
    }));

    const roomMsgsByRoom = new Map();
    (roomMsgsRes.data || []).forEach(m => {
      if (!roomMsgsByRoom.has(m.room_id)) roomMsgsByRoom.set(m.room_id, []);
      roomMsgsByRoom.get(m.room_id).push({
        id: m.id,
        senderId: m.sender_id,
        text: m.text || "",
        img: m.img || "",
        createdAt: Number(m.created_at) || Date.now(),
        reactions: m.reactions || { "❤️": 0, "🔥": 0, "👍": 0, "😂": 0 }
      });
    });

    const chatRooms = (roomsRes.data || []).map(r => ({
      id: r.id,
      name: r.name,
      icon: r.icon || "💬",
      topic: r.topic || "",
      createdBy: r.created_by,
      createdAt: Number(r.created_at) || Date.now(),
      messages: roomMsgsByRoom.get(r.id) || []
    }));

    const dmMsgsByDm = new Map();
    (dmMsgsRes.data || []).forEach(m => {
      if (!dmMsgsByDm.has(m.dm_id)) dmMsgsByDm.set(m.dm_id, []);
      dmMsgsByDm.get(m.dm_id).push({
        id: m.id,
        senderId: m.sender_id,
        system: Boolean(m.system),
        text: m.text || "",
        img: m.img || "",
        videoUrl: m.video_url || "",
        videoId: m.video_url ? m.id : null,
        videoDuration: m.video_duration != null ? Number(m.video_duration) : null,
        createdAt: Number(m.created_at) || Date.now(),
        reactions: m.reactions || { "❤️": 0, "🔥": 0, "👍": 0, "😂": 0 }
      });
    });

    const directMessages = (dmsRes.data || []).map(dm => ({
      id: dm.id,
      participants: Array.isArray(dm.participants) ? dm.participants : [],
      updatedAt: Number(dm.updated_at) || Date.now(),
      messages: dmMsgsByDm.get(dm.id) || []
    }));

    const events = (eventsRes.data || []).map(ev => ({
      id: ev.id,
      title: ev.title,
      venue: ev.venue,
      date: ev.date,
      capacity: Number(ev.capacity) || 100,
      rsvps: Number(ev.rsvps) || 0,
      desc: ev.description || ""
    }));

    const polls = (pollsRes.data || []).map(pl => ({
      id: pl.id,
      question: pl.question,
      options: Array.isArray(pl.options) ? pl.options : []
    }));

    return {
      members: (membersRes.data || []).map(mapMemberRow),
      photos,
      chatRooms,
      directMessages,
      events,
      polls
    };
  }

  function schedulePull() {
    if (pullTimer) clearTimeout(pullTimer);
    pullTimer = setTimeout(async () => {
      if (!onRemoteState) return;
      try {
        const snap = await fetchCloudSnapshot();
        onRemoteState(snap);
      } catch {}
    }, 140);
  }

  let realtimeStarted = false;
  let newMessageListeners = [];
  function emitNewMessage(table, row) {
    if (!row) return;
    newMessageListeners.forEach(fn => {
      try { fn(table, row); } catch {}
    });
  }

  function startRealtime(callback) {
    onRemoteState = callback;
    if (realtimeStarted) return;
    realtimeStarted = true;

    const tables = [
      "members", "photos", "photo_comments", "chat_rooms", "chat_messages",
      "direct_messages", "dm_messages", "events", "polls"
    ];
    const channel = client.channel("akoko-hangout-live");
    tables.forEach(table => {
      channel.on("postgres_changes", { event: "*", schema: "public", table }, payload => {
        if (payload && payload.eventType === "INSERT" && (table === "chat_messages" || table === "dm_messages")) {
          emitNewMessage(table, payload.new);
        }
        schedulePull();
      });
    });
    channel.subscribe();

    // Gentle LTE fallback refresh every 12s while page is visible
    setInterval(() => {
      if (document.visibilityState === "visible" && ready) {
        schedulePull();
      }
    }, 12000);
  }

  window.AkokoCloud = {
    url: SUPABASE_URL,
    isReady: () => ready,
    getStatus: () => status,
    onStatusChange: fn => { statusListeners.push(fn); fn(status, ""); },
    onNewMessage: fn => { if (typeof fn === "function") newMessageListeners.push(fn); },
    init: async callback => {
      startRealtime(callback);
      return await fetchCloudSnapshot();
    },
    pull: fetchCloudSnapshot,
    uploadImageSource,
    uploadVideoFile,

    async signup({ username, password, anonAlias, color, spot = "" }) {
      const cleanSpot = String(spot || "").trim();
      let { data, error } = await client.rpc("akoko_signup", {
        p_username: username,
        p_password: password,
        p_anon_alias: anonAlias,
        p_color: color,
        p_spot: cleanSpot
      });
      if (error && /could not find the function|p_spot/i.test(error.message || "")) {
        const retry = await client.rpc("akoko_signup", {
          p_username: username,
          p_password: password,
          p_anon_alias: anonAlias,
          p_color: color
        });
        data = retry.data;
        error = retry.error;
        if (!error && data && cleanSpot) {
          try {
            const upd = await client.rpc("akoko_update_identity", {
              p_member_id: data.id,
              p_real_name: "",
              p_spot: cleanSpot,
              p_global_reveal: null,
              p_reveal_target: null,
              p_reveal_to_target: null
            });
            if (!upd.error && upd.data) data = upd.data;
          } catch {}
        }
      }
      if (error) throw new Error(error.message);
      return mapMemberRow(data);
    },

    async login({ username, password }) {
      const { data, error } = await client.rpc("akoko_login", {
        p_username: username,
        p_password: password
      });
      if (error) throw new Error(error.message);
      return mapMemberRow(data);
    },

    async updateFriends(memberId, friends) {
      const { data, error } = await client.rpc("akoko_update_friends", {
        p_member_id: memberId,
        p_friends: friends
      });
      if (error) throw new Error(error.message);
      return mapMemberRow(data);
    },

    async updateIdentity({ memberId, realName, spot, globalReveal = null, revealTarget = null, revealToTarget = null }) {
      const { data, error } = await client.rpc("akoko_update_identity", {
        p_member_id: memberId,
        p_real_name: realName,
        p_spot: spot,
        p_global_reveal: globalReveal,
        p_reveal_target: revealTarget,
        p_reveal_to_target: revealToTarget
      });
      if (error) throw new Error(error.message);
      return mapMemberRow(data);
    },

    async createRoom({ memberId, name, topic, icon }) {
      const { data, error } = await client.rpc("akoko_owner_create_room", {
        p_member_id: memberId,
        p_name: name,
        p_topic: topic,
        p_icon: icon
      });
      if (error) throw new Error(error.message);
      return data;
    },

    async deleteRoom({ memberId, roomId }) {
      const { error } = await client.rpc("akoko_owner_delete_room", {
        p_member_id: memberId,
        p_room_id: roomId
      });
      if (error) throw new Error(error.message);
    },

    async addPhoto(photo) {
      const publicUrl = await uploadImageSource(photo.src, "photos");
      const { error } = await client.from("photos").insert({
        id: photo.id,
        author_id: photo.authorId || null,
        author: photo.author,
        location: photo.location || "Akoko Hangout",
        caption: photo.caption,
        tag: photo.tag || "Vibe",
        filter: photo.filter || "none",
        src: publicUrl,
        is_sample: false,
        reactions: photo.reactions || { "❤️": 1, "🔥": 0, "🎉": 0, "😍": 0 },
        created_at: photo.createdAt || Date.now()
      });
      if (error) throw new Error(error.message);
      return publicUrl;
    },

    async deletePhoto(photoId) {
      const { error } = await client.from("photos").delete().eq("id", photoId);
      if (error) throw new Error(error.message);
    },

    async updatePhotoReactions(photoId, reactions) {
      const { error } = await client.from("photos").update({ reactions }).eq("id", photoId);
      if (error) throw new Error(error.message);
    },

    async addPhotoComment(photoId, comment) {
      const { error } = await client.from("photo_comments").insert({
        id: comment.id,
        photo_id: photoId,
        author_id: comment.authorId || null,
        author: comment.author,
        text: comment.text,
        at: comment.at || Date.now()
      });
      if (error) throw new Error(error.message);
    },

    async addChatMessage(roomId, msg) {
      const imgUrl = msg.img ? await uploadImageSource(msg.img, "chat-rooms") : "";
      const { error } = await client.from("chat_messages").insert({
        id: msg.id,
        room_id: roomId,
        sender_id: msg.senderId || null,
        text: msg.text || "",
        img: imgUrl,
        reactions: msg.reactions || { "❤️": 0, "🔥": 0, "👍": 0, "😂": 0 },
        created_at: msg.createdAt || Date.now()
      });
      if (error) throw new Error(error.message);
      return imgUrl;
    },

    async updateChatMessageReactions(msgId, reactions) {
      const { error } = await client.from("chat_messages").update({ reactions }).eq("id", msgId);
      if (error) throw new Error(error.message);
    },

    async ensureDmThread(dm) {
      const { error } = await client.from("direct_messages").upsert({
        id: dm.id,
        participants: dm.participants,
        updated_at: dm.updatedAt || Date.now()
      }, { onConflict: "id" });
      if (error) throw new Error(error.message);
    },

    async addDmMessage(dmId, msg, videoFile = null) {
      const imgUrl = msg.img ? await uploadImageSource(msg.img, "dm-images") : "";
      let videoUrl = msg.videoUrl || "";
      if (videoFile) {
        videoUrl = await uploadVideoFile(videoFile);
      }
      const { error } = await client.from("dm_messages").insert({
        id: msg.id,
        dm_id: dmId,
        sender_id: msg.senderId || null,
        system: Boolean(msg.system),
        text: msg.text || "",
        img: imgUrl,
        video_url: videoUrl,
        video_duration: msg.videoDuration != null ? Number(msg.videoDuration) : null,
        reactions: msg.reactions || { "❤️": 0, "🔥": 0, "👍": 0, "😂": 0 },
        created_at: msg.createdAt || Date.now()
      });
      if (error) throw new Error(error.message);
      await client.from("direct_messages").update({ updated_at: msg.createdAt || Date.now() }).eq("id", dmId);
      return { imgUrl, videoUrl };
    },

    async updateDmMessageReactions(msgId, reactions) {
      const { error } = await client.from("dm_messages").update({ reactions }).eq("id", msgId);
      if (error) throw new Error(error.message);
    },

    async addEvent(ev) {
      const { error } = await client.from("events").insert({
        id: ev.id,
        title: ev.title,
        venue: ev.venue,
        date: ev.date,
        capacity: ev.capacity,
        rsvps: ev.rsvps,
        description: ev.desc || "",
        created_at: Date.now()
      });
      if (error) throw new Error(error.message);
    },

    async updateEventRsvps(evId, rsvps) {
      const { error } = await client.from("events").update({ rsvps }).eq("id", evId);
      if (error) throw new Error(error.message);
    },

    async addPoll(poll) {
      const { error } = await client.from("polls").insert({
        id: poll.id,
        question: poll.question,
        options: poll.options,
        created_at: Date.now()
      });
      if (error) throw new Error(error.message);
    },

    async updatePollOptions(pollId, options) {
      const { error } = await client.from("polls").update({ options }).eq("id", pollId);
      if (error) throw new Error(error.message);
    }
  };
})();
