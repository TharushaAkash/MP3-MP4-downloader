# MP3-MP4 Downloader

A full-stack web application that allows users to download audio (MP3) and video (MP4) content from various online sources.

## 📋 Table of Contents

- [Features](#features)
- [Project Structure](#project-structure)
- [Tech Stack](#tech-stack)
- [Prerequisites](#prerequisites)
- [Installation](#installation)
- [Usage](#usage)
- [Configuration](#configuration)
- [Project Layout](#project-layout)
- [Contributing](#contributing)
- [License](#license)

## ✨ Features

- Download MP3 audio files
- Download MP4 video files
- User-friendly web interface
- Mobile application support
- Backend API for content downloading
- CORS-enabled for cross-origin requests

## 🏗️ Project Structure

This is a monorepo containing three main components:

```
MP3-MP4-downloader/
├── backend/          # Node.js Express API server
├── frontend/         # React + Vite web application
├── mobile-app/       # Mobile application
├── package.json      # Root dependencies
└── .gitignore        # Git ignore rules
```

## 🛠️ Tech Stack

### Backend
- **Node.js** - JavaScript runtime
- **Express.js** - Web server framework
- **Mongoose** - MongoDB ODM
- **CORS** - Cross-Origin Resource Sharing
- **Dotenv** - Environment variable management
- **Exec** - Command execution

### Frontend
- **React 19.2.5** - UI library
- **Vite 8** - Build tool and dev server
- **TailwindCSS 4** - Utility-first CSS framework
- **Axios** - HTTP client
- **React Router** - Routing (as per dependencies)

### Tools & Development
- **ESLint** - Code linting
- **Tailwind CSS Vite Plugin** - Tailwind integration

## 📦 Prerequisites

- **Node.js** (v14 or higher)
- **npm** (comes with Node.js)
- **MongoDB** (for backend database)

## 🚀 Installation

### 1. Clone the Repository

```bash
git clone https://github.com/TharushaAkash/MP3-MP4-downloader.git
cd MP3-MP4-downloader
```

### 2. Install Dependencies

**Root dependencies:**
```bash
npm install
```

**Backend:**
```bash
cd backend
npm install
```

**Frontend:**
```bash
cd ../frontend
npm install
```

## 💻 Usage

### Running the Backend

```bash
cd backend
npm start
```

The backend server will start on the configured port (typically `http://localhost:3000` or as specified in your `.env`).

### Running the Frontend

```bash
cd frontend
npm run dev
```

The development server will start on `http://localhost:5173` (default Vite port).

### Building for Production

**Frontend:**
```bash
cd frontend
npm run build
npm run preview
```

## ⚙️ Configuration

### Backend Configuration

Create a `.env` file in the `backend` directory:

```env
PORT=3000
MONGODB_URI=mongodb://localhost:27017/mp3-mp4-downloader
NODE_ENV=development
```

### Frontend Configuration

Create a `.env` file in the `frontend` directory:

```env
VITE_API_URL=http://localhost:3000/api
```

## 📁 Project Layout

### Backend (`/backend`)
- Main API endpoints for downloading MP3/MP4 content
- Database models and schemas
- Middleware for CORS and authentication

### Frontend (`/frontend`)
- React components for the user interface
- Pages for downloading content
- Responsive design with TailwindCSS

### Mobile App (`/mobile-app`)
- Mobile application for iOS/Android
- Native or cross-platform implementation

## 🤝 Contributing

Contributions are welcome! Please follow these steps:

1. Fork the repository
2. Create your feature branch (`git checkout -b feature/AmazingFeature`)
3. Commit your changes (`git commit -m 'Add some AmazingFeature'`)
4. Push to the branch (`git push origin feature/AmazingFeature`)
5. Open a Pull Request

## 📝 License

This project is licensed under the ISC License - see the LICENSE file for details.

---

## 🆘 Support

For support, open an issue on the [GitHub Issues](https://github.com/TharushaAkash/MP3-MP4-downloader/issues) page.

## 📧 Contact

**Author:** TharushaAkash  
**GitHub:** [@TharushaAkash](https://github.com/TharushaAkash)

**Contributor:** nadeesh-d  
**GitHub:** [@nadeesh-d](https://github.com/nadeesh-d)
