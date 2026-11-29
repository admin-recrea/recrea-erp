importScripts('https://www.gstatic.com/firebasejs/10.12.2/firebase-app-compat.js');
importScripts('https://www.gstatic.com/firebasejs/10.12.2/firebase-messaging-compat.js');

firebase.initializeApp({
  apiKey: "AIzaSyDpG7SZFvx0k0SNgHTD5YSs35l89TiHh28",
  authDomain: "recreaerp.firebaseapp.com",
  projectId: "recreaerp",
  storageBucket: "recreaerp.firebasestorage.app",
  messagingSenderId: "433026103909",
  appId: "1:433026103909:web:6ab2724d2e265f8a30a48c",
  measurementId: "G-YBMZ9ZW3BW"
});

const messaging = firebase.messaging();

messaging.onBackgroundMessage((payload) => {
  const title = payload.notification?.title || 'Centro Infantil Recrea';
  const body = payload.notification?.body || 'Tienes una nueva notificación.';
  self.registration.showNotification(title, {
    body: body,
    icon: '/icons/Icon-192.png',
    badge: '/icons/Icon-192.png',
    data: payload.data || {}
  });
});
